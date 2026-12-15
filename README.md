# terraform-aws-cryptpad

Terraform module for self-hosting [CryptPad](https://cryptpad.org/), an end-to-end encrypted collaborative document suite, on one AWS Spot instance, with sign-in through any OpenID Connect provider.

## What it builds

- An IPv6-only VPC with no NAT gateway. The instance has no public address and no inbound path except CloudFront's VPC origin and an EC2 Instance Connect Endpoint for break-glass SSH.
- One instance in an Auto Scaling group of one, on Spot unless `spot_enabled` is false. Amazon Linux 2023 on Graviton, kept current by the keel `ami-updater`.
- A CloudFront distribution with one ACM certificate for the main and the sandbox hostname. CloudFront adds HSTS (two years, `includeSubDomains`) and nothing else: CryptPad's server sets its own CSP and cross-origin headers, and tells the two hostnames apart by the `Host` header, which the distribution forwards untouched.
- keel's `vpc-origin-repoint`: the VPC origin, and a Lambda that repoints it at the replacement instance after every Spot reclaim or refresh. The Lambda rewrites only the VPC origin's domain name and id, so Terraform owns the rest of the distribution and reads the origin's domain from the running instance.
- keel's `error-pages`: a private S3 origin that serves a static page for 502, 503 and 504, with the real status kept. A Spot reclaim, a refresh or a restart shows the page, with a "Try again" link and a refresh, instead of a bare 504. The pages replace every 502, 503 and 504 the distribution returns, including the application's own. `error_pages` sets the title, which defaults to `title`, and an optional stylesheet, which defaults to `theme_css`.
- An uptime probe and a status page, from `terraform-aws-status-page`: a Lambda requests the main host every minute, an alarm on the result and the backup-failure rule email `alarm_email`, and `/_status/` on the main host shows uptime, incidents, changes and Spot warnings from CloudWatch, so it renders while CryptPad is down. The page is public and redacted, with no instance detail. Its alerts topic is the spine's one alarm topic, the `alarm_topic_arn` output, which the AMI updater, the watchdogs and a caller's own alarms notify too.
- An optional brand: `theme_css`, `icon_svg` and `favicon` are delivered to the instance, which installs them over CryptPad's stock theme, logos and favicons. A change to any of them replaces the instance.
- An optional suite: `suite`, `title` and `fonts` make CryptPad one app among several. See [Suite](#suite).
- An encrypted EBS data volume with an AWS Backup plan (keel `data-volume`). Every user's encrypted data lives there.
- A CodeBuild project that bundles CryptPad, the `cryptpad/sso` plugin and a Node.js runtime and publishes them to S3. The instance polls S3 and installs the release itself, so it needs no route to GitHub.

The module has no provider, backend or DNS zone. The caller passes both AWS providers and publishes `dns_records` wherever the domain's DNS lives.

## Security model

CryptPad encrypts documents in the browser, so the server stores only ciphertext. Sign-in through an identity provider alone would weaken that, so `sso_drive_key` chooses how the drive key is derived:

- `required` (the default): every account has a CryptPad password of its own that feeds the drive's key derivation, so the server holds nothing that opens a drive. Cost: a second credential per person, and a forgotten CryptPad password cannot be recovered by an administrator, only from a backup the person saved. The module replaces the English registration hint to say so; other languages keep CryptPad's stock text.
- `optional`: the sign-in form offers a CryptPad password and accepts an empty one.
- `off`: sign-in through the identity provider alone. The plugin then stores a per-account seed that the server can read and returns at every login, so the instance operator, anyone with access to its volume, snapshots or backups, and anyone who can sign in as the user can open the drive.

Switching to `required` later leaves existing accounts without a password as they are. Registration is limited to single sign-on in every mode.

The OIDC client secret is not an input. The instance reads it from Cognito with `DescribeUserPoolClient` at install time, so it stays out of this module's state.

## Usage

```hcl
module "cryptpad" {
  source = "git::https://github.com/kjiwa/terraform-aws-cryptpad.git?ref=<commit sha>" # vX.Y.Z

  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  hosts        = { main = "docs.example.com", sandbox = "docs-sandbox.example.com" }
  oidc         = { issuer = "https://cognito-idp.<region>.amazonaws.com/<pool id>", client_id = "<app client id>", user_pool_id = "<pool id>" }
  node_version = "24.11.1"
  alarm_email  = "alerts@example.com"
}
```

See [examples/minimal](examples/minimal). The identity provider needs a confidential client whose callback is `https://<hosts.main>/ssoauth`.

## Suite

`suite` names the product CryptPad belongs to, its home page and its apps. The instance then:

- shows the icon and `suite.name`, linked to `suite.url`, on the toolbar and on the sign-in, password, information and not-found pages. The toolbar adds a menu button naming the current app, that lists Home and the apps; the other pages show the home link only. Apps may share `hosts.main`: the one whose path the page is under is current, and any other page belongs to the app at `/login/` or `/drive/`;
- sizes the toolbar, menus, buttons, drive tree and gate pages from the suite kit, `suite_css`, which is the stylesheet every app of the suite shares, so the bars of the apps match;
- draws the drive tree and the category list of every sidebar page as the kit's sidebar row, and above 600px runs the sidebars of the drive and of a team's drive up to the top bar, with the second toolbar row over the content only;
- shows the account as a square button, with the name and address in its panel;
- sends the toolbar menu's Log out to `<suite.url>#/sign-out`, which that page must treat as signing out of the identity provider (Settings' "Log out everywhere" and account deletion end only the CryptPad session);
- names the instance after `suite.name`, and replaces CryptPad's own names with `title` and "Drive" in English and in every language the release offers.

CloudFront redirects a browser from the main host's `/`, `/index.html`, `/features.html` and `/contact.html` to `suite.url`. The error pages' "Try again" link points at `/`, so it lands there too.

The switcher, the names and the not-found page come from edits the converge script makes to copies of the release's own files, listed in `build/app/instance/brand-patches.json`. A release that no longer matches an edit keeps its own file and the converge log says so. `scripts/check-brand-anchors.sh` checks the edits and every language against the default `cryptpad_version`.

`tests/chrome` builds a CryptPad the way an instance installs it and asserts in Chromium that the toolbar, menus and sidebars match the kit's tokens and that controls take the page's font: `sh tests/chrome/install.sh && node --test tests/chrome/chrome.test.mjs`. `tests/chrome/suite-kit.ref` pins the kit it fetches.

Removing `suite` removes the edits at the next replacement. The instance keeps its name until the admin panel changes it. A document's tab title stays the document's name, as CryptPad sets it.

## First apply

The certificate and the distribution each wait on DNS records that exist only after the step before.

1. Apply `module.edge.aws_acm_certificate.this`, then publish the validation records. A targeted apply does not write outputs, so read them with `aws acm describe-certificate --region us-east-1`.
2. Apply everything. The edge waits for the Auto Scaling group to launch an instance, because CloudFront rejects a VPC origin with no real target. A plan with no running instance fails on the edge's instance lookup, with a message to wait for the group to launch one and apply again; it also fails during a Spot replacement, until the new instance runs. S3 may not have started delivering event notifications when the first build source is written, so if `aws codebuild list-builds-for-project --project-name <build_project_name>` is empty, start one with `aws codebuild start-build`. The instance installs the release at its next converge tick, within five minutes of the build finishing.
3. Publish the two host CNAMEs from `dns_records`.

## Sizing

`memory_mib` bounds the instance's memory, not its type. The group launches the cheapest arm64 Graviton type that has at least the current floor of memory and at most `memory_mib.max`, and it starts at `memory_mib.min`. The default `{ min = 1024, max = 8192 }` spans `t4g.micro` through `t4g.large`.

The fit watchdog on the instance runs every five minutes and decides when the floor should move within the bounds. The instance holds only `lambda:InvokeFunction` on one function: the watchdog asks keel's memory-floor function (`<name>-memory-floor`) to write the new floor into the group, then replaces the instance each time through the same drain as the other watchdogs:

- Up, promptly: the CryptPad cgroup logged an out-of-memory kill, memory pressure stayed high, or use stayed above 85% of RAM. The floor doubles, capped at `memory_mib.max`.
- Down, after 14 quiet days: every daily maximum stayed under 25% of RAM, so half the RAM would stay under half used, with no pressure and no kill. The floor halves, never below `memory_mib.min`, and only once the instance is older than `rightsize_min_uptime_hours`.
- At the maximum: when the floor is already `memory_mib.max` and more is needed, one email names `memory_mib.max` as the setting to raise.

Every move and every at-maximum notice goes to the alarm topic. The history lives on the data volume (`/var/lib/cryptpad/.fit`), so a replacement keeps it, and a resize starts a fresh window. Terraform sets only the starting floor and ignores later changes to it, so raising `memory_mib.min` does not move a running group, and a group upgraded from 0.2.x keeps its old floor of 2048 MiB until the watchdog lowers it after 14 quiet days. To start lower at once, update the group's `MemoryMiB.Min` with `aws autoscaling update-auto-scaling-group`, which replaces the instance. If the memory-floor function refuses or cannot be invoked, one email says so and names its log group, `/aws/lambda/<name>-memory-floor`. Setting `CRYPTPAD_FIT_DRY_RUN=1` in the watchdog's environment makes it log what it would do and change nothing.

Auto Scaling on memory would add instances, which one CryptPad node cannot use, and EC2 has no in-place resize; the floor is the lever left.

## Cost

Spot prices read for ca-central-1 on 2026-12-06 in the volume's zone, 10 GiB data volume, backups local. The instance is one of these, chosen by the watchdog:

| Size | Spot per hour | Instance per month | Total per month |
|---|---|---|---|
| `t4g.micro`, 1 GiB | $0.0027 | $1.97 | about $3.60 |
| `t4g.small`, 2 GiB | $0.0068 | $4.96 | about $6.60 |
| `t4g.medium`, 4 GiB | $0.0139 | $10.15 | about $11.80 |
| `t4g.large`, 8 GiB | $0.0320 | $23.36 | about $25.00 |

Every size adds the same $1.64: root volume (8 GiB gp3 at $0.088 per GiB) $0.70, data volume (10 GiB gp3) $0.88, backup snapshots (incremental, about $0.05 per GiB stored) under $0.10 at this scale. CloudFront, CodeBuild, Lambda, EventBridge, S3, SSM and the watchdog's calls stay inside free tiers. `spot_enabled = false` pays On-Demand, which is $0.0184 per hour for `t4g.small` (about $13 a month) and roughly three times Spot at every size. A public IPv4 address ($3.65) is avoided, and there is no NAT gateway, load balancer or WAF. Egress to the internet is billed at the standard rate beyond the free allowance. The measured bill replaces this table after a full billing month.

`storage_limit_mib` caps each person's drive and each team's, 1 GiB by default. All drives share the data volume with deleted documents still in CryptPad's archive, so when the quota times the number of people and teams nears `data_volume_size_gib`, raise that too. The volume grows online, within five minutes of the apply, and cannot shrink.

## Operations

- The first administrator: while no administrator exists the server writes an install token to `decrees/decree.ndjson` on the data volume, as an `ADD_INSTALL_TOKEN` entry. The install page is `https://<hosts.main>/install/#<token>` (the URL form is read from CryptPad's source, not tested). That page creates a classic username and password account, because enforcement of single sign-on is a client-side UI feature. Alternatively set `admin_keys` to the signing key shown in Settings after a first sign-in, which renders into `adminKeys` in `config.js`.
- A new release is a change to `cryptpad_version`, `sso_plugin_version` or `node_version`: the apply writes the build source and the instance installs the result.
- Restoring: follow the [restore runbook](docs/restore.md).
- Adding an off-site account to a live deployment: [switch the volume to `cross_account`](docs/restore.md#switch-an-existing-volume-to-cross_account).
- Break-glass: open an EC2 Instance Connect Endpoint tunnel to the instance.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.15 |
| archive | >= 2.4 |
| aws | >= 6.45 |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| alarm\_email | Address that receives the operational alarms: site down and recovered, backup failures, the AMI updater and the watchdogs. Confirm the SNS subscription from the email after the first apply. | `string` | n/a | yes |
| hosts | Fully qualified hostnames CryptPad serves: the main origin and the sandbox origin it isolates untrusted content on. The sandbox must be a different hostname, and one certificate covers both. | ```object({ main = string sandbox = string })``` | n/a | yes |
| node\_version | Node.js release the bundle ships, which must satisfy the engines CryptPad declares for cryptpad\_version. | `string` | n/a | yes |
| oidc | OIDC client CryptPad signs people in with. issuer is the identity provider's issuer URL, client\_id its app client and user\_pool\_id the Cognito pool the instance reads the client secret from at boot, so no secret passes through this module's inputs. | ```object({ provider_name = optional(string, "Single sign-on") issuer = string client_id = string user_pool_id = string })``` | n/a | yes |
| admin\_keys | Public signing keys of CryptPad administrators, rendered into adminKeys. A key is shown in the user's Settings after a first sign-in. | `list(string)` | `[]` | no |
| ami\_id | Pins the arm64 AMI by ID, which stops the AMI updater from moving it. Null follows the latest Amazon Linux 2023 image. | `string` | `null` | no |
| ami\_max\_age\_days | Age in days past which the running instance's AMI makes the AMI updater replace the instance, once a newer one is targeted. The replacement is an outage of several minutes. Ignored with ami\_id. | `number` | `14` | no |
| backup | Backup of the data volume through one AWS Backup plan: local, cross\_region, cross\_account or disabled. See the keel data-volume module for each mode. | ```object({ mode = optional(string, "local") schedule = optional(string, "cron(0 3 * * ? *)") retention_days = optional(number, 7) remote_retention_days = optional(number, 0) account_id = optional(string) dest_vault_name = optional(string) })``` | `{}` | no |
| backup\_region | Destination region for off-site backup copies. The replica vault exists there only under cross\_region. | `string` | `"us-east-2"` | no |
| cryptpad\_version | CryptPad git tag the build installs. | `string` | `"2026.10.2"` | no |
| data\_volume\_size\_gib | Size in GiB of the encrypted EBS volume holding every user's data. It cannot shrink, and growing it is an online operation. | `number` | `10` | no |
| data\_volume\_snapshot\_id | Snapshot to create the data volume from when a deployment is first applied, for rebuilding from a backup. A live deployment restores as docs/restore.md describes. Null creates an empty volume. | `string` | `null` | no |
| enforce\_mfa | Ask every user for a TOTP code at login, through CryptPad's mandatory two-factor setting. Whether it applies to sign-ins through the identity provider is unverified, so leave it off unless a test shows it does. | `bool` | `false` | no |
| error\_pages | Title and optional stylesheet (theme\_css) of the 502, 503 and 504 pages CloudFront serves while the instance is down. An omitted title follows title. | ```object({ title = optional(string) theme_css = optional(string) })``` | `{}` | no |
| favicon | Base64 of the PNG and ICO files that replace every CryptPad favicon. Null keeps the stock ones. | ```object({ png_base64 = string ico_base64 = string })``` | `null` | no |
| fonts | Web fonts CryptPad, the error pages and the status page serve and declare (list of objects); theme\_css names the families it uses. | ```list(object({ family = string weight = number woff2_base64 = string }))``` | `[]` | no |
| icon\_svg | SVG markup for the CryptPad logos, the suite bar and the error and status page icons. Null keeps the stock ones. | `string` | `null` | no |
| memory\_mib | Bounds in MiB on the instance's memory, each a power of two. The group launches the cheapest arm64 Graviton type with at least the current floor, and the fit watchdog moves the floor between min and max as measured memory use demands, replacing the instance each time. The default spans t4g.micro to t4g.large. | ```object({ min = number max = number })``` | ```{ "max": 8192, "min": 1024 }``` | no |
| name | Prefix for resource names, and the Project tag value the instance, its IAM conditions and the repoint Lambda key on. | `string` | `"cryptpad"` | no |
| rightsize\_min\_uptime\_hours | Minimum instance uptime before the rightsize watchdog may force a replacement, which bounds churn. | `number` | `3` | no |
| rightsize\_schedule | systemd OnCalendar expression for the rightsize watchdog, which replaces the instance when the cheapest eligible Spot pool costs at most 75% of the current type's price. Spot only. | `string` | `"*-*-* 09:00:00 UTC"` | no |
| spot\_enabled | Run the instance on Spot. False runs it On-Demand, at roughly three times the price and without reclaim outages. | `bool` | `true` | no |
| sso\_drive\_key | Whether sign-in needs a personal CryptPad password: required (the default, so the server holds nothing that opens a drive), optional, or off (the server holds a per-account seed that opens the drive). | `string` | `"required"` | no |
| sso\_plugin\_version | cryptpad/sso git tag the build installs. It must support the CryptPad version. | `string` | `"1.0.0"` | no |
| storage\_limit\_mib | Quota in MiB of each person's and each team's drive, rendered into defaultStorageLimit. A default limit set in the admin panel overrides it. | `number` | `1024` | no |
| suite | Suite CryptPad belongs to (object): its name, its home url, and the apps listed after Home in the order given; every url is an https:// URL and the home url has no #. It adds the app switcher, names the instance, sends sign-out and the root to the home url and replaces CryptPad's names. null keeps CryptPad as it ships. | ```object({ name = string url = string apps = optional(list(object({ name = string url = string })), []) })``` | `null` | no |
| suite\_css | The suite kit stylesheet (string) that sizes the toolbar, menus, buttons and gate pages; its first line must be /* suite-kit 1 */ and it must declare --nav-current, as the kit of passkey-portal v0.12.0 or later does. Required with suite. | `string` | `null` | no |
| theme\_css | Stylesheet whose :root colour tokens, and optional --font-body, --font-display, --focus and --radius, restyle CryptPad, the error pages and the status page. Null keeps the stock themes. | `string` | `null` | no |
| title | Name of this application, on the error and status pages and, with a suite, in place of CryptPad's. | `string` | `"Docs"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| alarm\_topic\_arn | ARN of the alarm topic: the site-down alarm, the AMI updater, the watchdogs and the backup-failure rule notify it, and the callers' own alarms may too. |
| asg\_name | Auto Scaling group name, for instance refreshes and break-glass access. |
| build\_project\_name | CodeBuild project that builds the bundle, for starting a rebuild by hand. |
| dns\_records | Records to publish at the DNS host: the certificate validation records and a CNAME from each host to the distribution. |
| instance\_role\_arn | ARN of the instance's IAM role. |
| launch\_url | The portal tile target: with single sign-on forced and one provider, CryptPad's login page starts SSO without a click and sends an already signed-in browser to the drive. |
| status\_url | URL of the public status page, served while CryptPad is down. |
| volume\_id | ID of the data volume holding every user's data. |
<!-- END_TF_DOCS -->

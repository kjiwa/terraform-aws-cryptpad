# Changelog

All notable changes are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/2.0.0/), and the project follows [Semantic Versioning](https://semver.org/). Until 1.0.0, a minor release may include breaking changes.

## [0.15.0] - 2026-12-24

Needs a new apply.

### Changed

- keel v0.15.0 and status-page v0.18.0. The availability function runs with 512 MB where it had 128, so latency figures step down at the apply.

### Upgrade

- The `<name>-availability` CloudWatch dashboard is destroyed.
- The repoint Lambda polls every 5 minutes, not every minute.
- The AMI updater gains a parameter holding the reason of the refresh it started.

## [0.14.0] - 2026-12-14

Needs a new apply; the apply replaces the instance.

### Added

- `storage_limit_mib`, the quota of each person's and each team's drive, 1024 by default. CryptPad's own default, which earlier releases used, is 50 MB.

### Fixed

- Raising `data_volume_size_gib` now grows the filesystem on the data volume too. Until this release only the EBS volume grew.

### Removed

- The `chat_url` output.

## [0.13.1] - 2026-12-11

Needs a new apply; the apply replaces the instance.

### Fixed

- With `suite`, the account panel hangs from the bottom edge of the bar and ends at the avatar's right edge, as the other apps' menus do, instead of opening 7px higher and 5px further left.

## [0.13.0] - 2026-12-10

Needs a new apply; the apply replaces the instance.

### Added

- `chat_url`, a tile target for team chat.

### Fixed

- With `suite`, apps that share the documents hostname no longer all count as current: the switcher names the one whose path the page is under, and otherwise the documents app.

## [0.12.1] - 2026-12-08

Needs a new apply. The apply changes the response headers policy in place.

### Changed

- HSTS lasts two years and sends `includeSubDomains`, so every subdomain of the main and sandbox hostnames must serve HTTPS.

## [0.12.0] - 2026-12-08

Needs a new apply; the apply replaces the instance.

### Changed

- With `suite`, the drive tree and the category list of every sidebar page are the suite kit's sidebar row: transparent, 44px tall, with the current row tinted and bold, and no cards or shadows. Calendar entries take the row's box and hover.
- `suite_css` must declare `--nav-current`, so it must be the kit of passkey-portal v0.12.0 or later.
- With `suite`, above 600px the sidebars of the drive and of a team's drive run from the top bar down, and the second toolbar row sits over the content only.
- With `suite`, the storage bar's track and fill are the theme's, so an empty bar does not read as a full one.
- Every keel module is pinned to v0.12.0, whose error pages put the status link below the card.

## [0.11.0] - 2026-12-07

Needs a new apply; the apply replaces the instance.

### Added

- `status_url` output: the status page's URL, for a portal or another app to link to.

### Changed

- With `suite`, the drive's sidebar and the category list of the settings page, and of every page that shares its layout, are ruled off from their content above 600px.

## [0.10.0] - 2026-12-07

Needs a new apply; the apply replaces the instance.

### Added

- `suite_css`: the suite kit stylesheet, required with `suite`. The toolbar, menus, buttons, drive tree and gate pages take their metrics from it, and the error and status pages take it too.
- The switcher is one menu button naming the current app, built on CryptPad's own dropdown. The account is a square button; its panel opens with the account's name and address.
- The not-found page is a gate card.
- With `suite`, "CryptDrive" and "CryptPad" are renamed in every language the release offers. `scripts/check-brand-anchors.sh` checks each one.
- A Chromium test of the rendered toolbar against the kit, in `tests/chrome` and the `chrome` CI job.

### Changed

- The toolbar is 1px taller than the kit's bar height, to include its border. The title starts after the switcher and shares one row with the save state. Below 30rem the wordmark and the title's pencil are hidden, so the title has the room.
- Buttons are sentence case at the kit's control size; the drive tree is `--sidebar` wide.
- The error pages' `suite` is `{ name, url }`, and the error pages and status page pin keel v0.11.0 and status-page v0.15.0.

## [0.9.1] - 2026-12-07

Needs a new apply; the apply replaces the instance.

### Fixed

- With `suite`, the not-found, sign-in and password pages load `fonts` instead of falling back to a system font.
- An `icon_svg` with only a `viewBox` no longer pushes the loading screen's logo off centre, nor, with `suite`, the placeholder's.
- With `suite`, the browser tab reads `title` while an app loads, instead of "CryptPad".

## [0.9.0] - 2026-12-07

Needs a new apply; the apply replaces the instance.

### Added

- `suite` (`name`, `url`, `apps`): CryptPad reads as one app of a suite.
  - The toolbar and the sign-in, password and not-found pages show the icon and suite name, linked to `url`, and an app switcher. In the toolbar they replace CryptPad's drive link. Footers are gone from CryptPad's information pages.
  - Toolbar and drive buttons take the suite's secondary style, and the drive's New its primary one.
  - Log out lands on `<url>#/sign-out`.
  - A browser that asks the main host for `/`, `/index.html`, `/features.html` or `/contact.html` is redirected to `url` by a CloudFront function. A client that asks for no HTML, such as the uptime probe, still reaches CryptPad.
  - The instance is named after the suite, through the decree the admin panel writes.
  - "CryptDrive" reads "Drive" and "CryptPad" reads `title` on the loading screens and in the English strings people meet.
- `title` (default `Docs`): the application's name.
- `fonts`: web fonts CryptPad, the error pages and the status page serve and declare.
- The error and status pages take the suite bar, icon, fonts and `theme_css` colours.

### Changed

- Donation buttons and the donation popup are off (`removeDonateButton`).
- The error pages and the status page are titled after `title`, so "Documents" becomes "Docs".
- keel v0.10.2's `error-pages` reads `--text` and `--on-accent`. A caller of `error_pages.theme_css` renames `--fg` to `--text` and `--accent-fg` to `--on-accent`.
- `terraform-aws-status-page` v0.14.1 serves the status page.

## [0.8.0] - 2026-12-06

Needs a new apply; the apply replaces the instance.

### Added

- `theme_css`: the `:root` colour tokens and optional `--font-body` restyle CryptPad in both colour schemes. The converge script appends them to the release's own theme files, so they survive upgrades.
- `icon_svg`: replaces the CryptPad logos and the status page icon.
- `favicon` (`png_base64`, `ico_base64`): replaces every favicon the release ships.

### Changed

- With `theme_css` set and no `error_pages.theme_css`, the error pages use `theme_css`. keel v0.9.1's `error-pages` applies `--font-body`.
- Config objects are uploaded from base64 and tracked with `source_hash`, so the first apply updates them all in place.
- The converge script writes everything under the data volume's `customize/` as the service user.
- The launch template is updated only after every config object is written.

## [0.7.1] - 2026-12-06

Needs a new apply to publish the new status page and its config.

### Added

- A [restore runbook](docs/restore.md) for the data volume.

### Fixed

- The status page no longer asks visitors to sign in: its config sets no `signInUrl`, and `terraform-aws-status-page` v0.13.1 then draws no sign-in prompt.

## [0.7.0] - 2026-12-06

Needs a new apply. The first apply creates the uptime recorder, the status page and their topic, modifies the distribution in place (two origins and seven ordered behaviors, plus the error page's status link), and destroys the old alarm topic and its subscription. The plan must show no change to the VPC origin's domain name or id; any change there means stop.

### Added

- An uptime probe, the `site-down` alarm, an episodes log and a backup-failure rule, from `terraform-aws-status-page` v0.13.0 (`modules/monitoring`).
- A status page at `/_status/` on the main host (`modules/status`), public and redacted: uptime, incidents, changes and Spot warnings. CryptPad has no session API to authenticate against, so the gated panels are off.
- `alarm_topic_arn` output, for callers' own alarms.

### Changed

- The status-page recorder's topic is the spine's one alarm topic. The AMI updater's alarms publish to it, and the watchdogs publish to it through the instance role. The error pages link to `/_status/`.

### Upgrade

- `aws_sns_topic.alarms` and `aws_sns_topic_subscription.alarm_email` are destroyed, and the new topic has the same subscription pending: AWS emails `alarm_email` a confirmation, and nothing is delivered until it is confirmed. A caller that passed the old topic's ARN elsewhere must switch to `alarm_topic_arn`.
- The Lambda concurrency quota of a new account is 10, which AWS keeps unreserved, so the status Lambda reserves none.

## [0.6.0] - 2026-12-06

Needs a new apply. The first apply modifies the distribution in place: it adds an origin, an ordered behavior and three custom error responses, and creates the error pages bucket. The plan must show no change to the VPC origin's domain name or id; any change there means stop.

### Added

- `error_pages` (`title`, `theme_css`): keel v0.9.0's `error-pages` serves a static 502, 503 and 504 page from a private S3 origin at `/_errors/*`, keeping the real status. A Spot reclaim shows the page instead of a bare 504. The pages apply to every 502, 503 and 504 the distribution returns, including the application's own.

### Changed

- The distribution no longer ignores changes to its origins. The origin's domain name is the running instance's private DNS name, read through a data source, and the VPC origin id still comes from SSM, so Terraform and the repoint Lambda agree. A plan fails with a message to wait for the Auto Scaling group and apply again while no instance is running.

## [0.5.0] - 2026-12-06

Needs a new apply. A change to the delivered config replaces the instance, and the default behaviour is unchanged.

### Added

- `sso_drive_key`: `required` (default), `optional` or `off`, mapped to the plugin's `cpPassword` and `forceCpPassword`. `off` leaves the drive key with a per-account seed the server can read; see the README's security model.
- `messages.js`, a CryptPad translation override installed to `customize/translations/` by the converge tick without a restart. In `required` mode it replaces the registration hint, which otherwise says the password is optional while the form rejects an empty one. Boot fetches it with the other config objects.

## [0.4.0] - 2026-12-06

Needs a new apply: it creates keel's memory-floor Lambda, its role and log group, and changes the instance role and launch template, which replaces the instance. No input changes are breaking.

### Changed

- The fit watchdog moves the memory floor by invoking keel v0.8.0's `memory-floor` Lambda, which holds the autoscaling and launch permissions and rewrites the group's policy. The instance role loses `autoscaling:UpdateAutoScalingGroup` and gains `lambda:InvokeFunction` on that one function.
- keel `data-volume`, `ami-updater` and `vpc-origin-repoint` are pinned to v0.8.0.

### Added

- `launch_url` output: the main host's `/login/` page, the portal tile target. With single sign-on forced and one provider, it starts SSO without a click and sends an already signed-in browser to the drive.
- `memory_floor_function_name` on the compute module, written to `instance.env` as `MEMORY_FLOOR_FUNCTION`.

## [0.3.0] - 2026-12-06

### Changed

- Breaking: `instance_types` is replaced by `memory_mib = { min, max }`, default `{ min = 1024, max = 8192 }`, each a power of two. The Auto Scaling group no longer lists types: it selects the cheapest arm64 Graviton type with at least the current memory floor and at most `max`, which spans `t4g.micro` through `t4g.large` by default. The first apply after upgrading changes the group's requirements and replaces the instance. Callers that set `instance_types` must remove it; a former 2 GiB floor is `memory_mib = { min = 2048, max = 4096 }`. An existing group keeps its current floor, because Terraform leaves the floor to the watchdog; see the README's sizing section to start lower.
- `cryptpad.service` caps memory at 80% of the instance instead of a fixed 1700M, because the instance now resizes.
- The delivery bucket also carries keel v0.7.0's `memory-fit-check.sh`, vendored beside the rightsize check; `scripts/check-keel-drift.sh` compares each vendored file with the tag it names.

### Added

- `cryptpad-fit-watchdog`, every five minutes: raises the memory floor on OOM kills or sustained pressure and lowers it after 14 quiet days, each time replacing the instance, and mails the alarms topic. At `memory_mib.max` it mails once per episode. The instance role gains `autoscaling:UpdateAutoScalingGroup` on its own group and `sns:Publish` on the alarms topic. Terraform ignores later changes to the group's memory floor, which the watchdog owns. `CRYPTPAD_FIT_DRY_RUN=1` logs the decision and changes nothing.
- `admin_keys`, a list of administrator signing keys rendered into `adminKeys`.
- README: a sizing section, and the cost table by size.

## [0.2.0] - 2026-12-06

### Changed

- The VPC origin and the repoint Lambda come from keel v0.6.1's `vpc-origin-repoint` module instead of this repository's copy. Every resource moves to the module through `moved` blocks without replacement, so the plan must show only moves and the Lambda's code update. The Lambda now budgets its runtime against its own deadline.
- The edge no longer outputs `vpc_origin_parameter_arn`; nothing read it.
- keel `data-volume` and `ami-updater` are pinned to v0.6.1.

## [0.1.2] - 2026-12-06

### Changed

- The edge waits for the Auto Scaling group through the group's id instead of a module-wide dependency, so an ordinary plan no longer shows spurious in-place updates of the repoint Lambda and its role. `asg_name` is a new edge input, and the instance is found by its group rather than its `Project` tag.

### Added

- README: a measured cost table and the first-administrator procedure.

## [0.1.1] - 2026-12-06

### Fixed

- The first apply failed: the VPC origin was created with a placeholder instance ID that CloudFront rejects. The edge now waits for the Auto Scaling group and stops with a clear message when no instance runs.
- The instance could not attach its data volume when the caller's default tags gave the volume a different `Project` tag. The volume is now named by ARN alone, and only the instance side keeps its tag condition.

### Changed

- The README says to start the first build by hand if S3's event notification had not propagated when the build source was written.

## [0.1.0] - 2026-12-06

### Added

- A single-instance CryptPad deployment: IPv6-only network, one Spot instance in an Auto Scaling group, a CloudFront distribution with a VPC origin that a Lambda keeps pointed at the running instance, and an encrypted data volume with AWS Backup.
- Sign-in through an OpenID Connect provider with the `cryptpad/sso` plugin. A personal CryptPad password is mandatory and registration is limited to single sign-on, so the server holds no key that opens a user's drive.
- A build that bundles CryptPad, the plugin and a Node runtime in CodeBuild and delivers them through S3, with no inbound path to the instance.

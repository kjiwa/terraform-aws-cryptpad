# Changelog

All notable changes are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/2.0.0/), and the project follows [Semantic Versioning](https://semver.org/). Until 1.0.0, a minor release may include breaking changes.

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

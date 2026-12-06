# Changelog

All notable changes are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/2.0.0/), and the project follows [Semantic Versioning](https://semver.org/). Until 1.0.0, a minor release may include breaking changes.

## [0.1.0] - 2026-12-06

### Added

- A single-instance CryptPad deployment: IPv6-only network, one Spot instance in an Auto Scaling group, a CloudFront distribution with a VPC origin that a Lambda keeps pointed at the running instance, and an encrypted data volume with AWS Backup.
- Sign-in through an OpenID Connect provider with the `cryptpad/sso` plugin. A personal CryptPad password is mandatory and registration is limited to single sign-on, so the server holds no key that opens a user's drive.
- A build that bundles CryptPad, the plugin and a Node runtime in CodeBuild and delivers them through S3, with no inbound path to the instance.

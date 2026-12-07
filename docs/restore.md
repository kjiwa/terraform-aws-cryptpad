# Restore runbook

The data volume holds everything that cannot be rebuilt: documents, accounts, uploads and the login salt. Terraform and the build rebuild the rest. Use this page when that data is lost or corrupted, or the workload account or region is gone. Anything written after the recovery point is lost. The same restore moves a volume to `cross_account`.

## Names

| Placeholder | Meaning |
|---|---|
| `<name>` | the module's `name` input (`cryptpad` by default) |
| `<module>` | the name of the `module` block that instantiates this module |
| `<region>` | the module's region |
| `<backup_region>` | the `backup_region` input |
| `<account>`, `<backup_account>` | the workload and backup account IDs |

Run workload-account commands with that account's administrator credentials, and backup-account commands with the backup account's. A restore never assumes a role across the two.

## Where the copies are

| Copy | Vault | Account and region | Retention | Present when `backup.mode` is |
|---|---|---|---|---|
| Local | `<name>-backup` | workload, `<region>` | `backup.retention_days` | anything but `disabled` |
| Replica | `<name>-backup-replica` | workload, `<backup_region>` | `backup.remote_retention_days` | `cross_region` |
| Off-site | `backup.dest_vault_name`, or `<name>-backup` | backup, `<backup_region>` | `backup.remote_retention_days` | `cross_account` |

A `remote_retention_days` of 0 means `retention_days`.

List a vault's recovery points, newest first:

```sh
aws backup list-recovery-points-by-backup-vault --region <region> \
  --backup-vault-name <name>-backup \
  --query 'reverse(sort_by(RecoveryPoints, &CreationDate))[:10].[CreationDate,Status,RecoveryPointArn]' \
  --output table
```

## Pick a path

| Situation | Do this |
|---|---|
| Bad change or corruption, account healthy | [Restore the local copy](#restore-the-local-copy), then [put the volume into service](#put-the-volume-into-service) |
| Local vault also lost, account healthy | [Copy back](#copy-back), then the same two steps |
| Workload account or region gone | [Restore where the copy lives](#restore-where-the-copy-lives) |
| No loss, adding the off-site copy | [Switch an existing volume to `cross_account`](#switch-an-existing-volume-to-cross_account) |

## Restore the local copy

The volume must land in the group's availability zone. The `<name>-backup` role carries both the backup and the restore service policies.

```sh
az="$(aws autoscaling describe-auto-scaling-groups --region <region> \
  --auto-scaling-group-names <name> \
  --query 'AutoScalingGroups[0].AvailabilityZones[0]' --output text)"
metadata="$(aws backup get-recovery-point-restore-metadata --region <region> \
  --backup-vault-name <name>-backup --recovery-point-arn <recovery-point-arn> \
  --query RestoreMetadata --output json |
  jq -c --arg az "$az" '. + {availabilityZone: $az}')"
```

Under `cross_account`, the volume must also keep the `alias/<name>-data` key. Before starting the restore job, add it to the metadata:

```sh
key="$(aws kms describe-key --region <region> --key-id alias/<name>-data \
  --query KeyMetadata.Arn --output text)"
metadata="$(printf '%s' "$metadata" |
  jq -c --arg key "$key" '. + {encrypted: "true", kmsKeyId: $key}')"
```

Then start the job:

```sh
aws backup start-restore-job --region <region> \
  --recovery-point-arn <recovery-point-arn> \
  --iam-role-arn arn:aws:iam::<account>:role/<name>-backup \
  --resource-type EBS --metadata "$metadata"
```

Poll until `Status` is `COMPLETED`. The new volume ID ends `CreatedResourceArn`.

```sh
aws backup describe-restore-job --region <region> --restore-job-id <restore-job-id> \
  --query '[Status,StatusMessage,CreatedResourceArn]'
```

## Put the volume into service

The data volume has `prevent_destroy`, so Terraform cannot replace it. Swap the restored volume into state instead. The old volume leaves state but stays in AWS. In the root:

1. Remove `data_volume_snapshot_id` from the module block if it is set.
2. Back up the state, then swap the volume:

   ```sh
   terraform state pull >state-before-restore.tfstate
   terraform state rm 'module.<module>.module.data_volume.aws_ebs_volume.this'
   terraform import 'module.<module>.module.data_volume.aws_ebs_volume.this' <restored-volume-id>
   ```

3. Plan. The data volume may update its tags, its type (a restore can create `gp2`), or its size if the recovery point predates a resize, and must not be destroyed or replaced; stop if it is. The instance policy, the launch template and the backup selection move to the new volume. With the group at 0, a full plan fails because the distribution needs a running instance, so plan the two modules that bring one up:

   ```sh
   terraform plan -out=restore.tfplan \
     -target='module.<module>.module.compute' -target='module.<module>.module.data_volume'
   ```

4. Apply. The group replaces its instance, or launches one if it is at 0, and the new one mounts the restored volume. The site is down until it converges. After a targeted plan, apply `restore.tfplan`, delete it (it holds secrets), then plan and apply the whole root once the instance is `InService`. If an apply stops with `Provider produced inconsistent final plan` on the distribution, wait for the instance refresh to finish, then plan and apply again.

   ```sh
   aws autoscaling describe-instance-refreshes --region <region> --auto-scaling-group-name <name>
   ```

The state backup holds secrets in plaintext. Delete it once the restore is verified.

## Switch an existing volume to cross_account

This starts from `local`; it does not cover `disabled` or `cross_region`. A volume created under `local` is on the `aws/ebs` key, which the backup account cannot use, and EBS cannot re-key a volume. Restore it onto `alias/<name>-data` instead. The off-site vault must exist first. The site is down from step 3 until the final apply converges.

1. Set `backup.mode = "cross_account"`, `backup.account_id` and `backup_region` on the module block.
2. Create the key and its alias. Until the volume is swapped, a full plan fails on its `prevent_destroy`.

   ```sh
   terraform apply -target='module.<module>.module.data_volume.aws_kms_alias.data[0]'
   ```

3. Stop the instance. `<volume-id>` is the module's `volume_id` output.

   ```sh
   aws autoscaling update-auto-scaling-group --region <region> --auto-scaling-group-name <name> \
     --min-size 0 --desired-capacity 0
   aws ec2 wait volume-available --region <region> --volume-ids <volume-id>
   ```

4. Back up the volume, and poll until `State` is `COMPLETED`:

   ```sh
   aws backup start-backup-job --region <region> --backup-vault-name <name>-backup \
     --lifecycle DeleteAfterDays=<days> \
     --resource-arn arn:aws:ec2:<region>:<account>:volume/<volume-id> \
     --iam-role-arn arn:aws:iam::<account>:role/<name>-backup
   aws backup describe-backup-job --region <region> --backup-job-id <backup-job-id> \
     --query '[State,StatusMessage,RecoveryPointArn]'
   ```

5. [Restore the local copy](#restore-the-local-copy) from that recovery point, with the key added to the metadata.
6. [Put the volume into service](#put-the-volume-into-service). The apply also adds the copy action and returns the group to 1.
7. Do the checks [after a restore](#after-a-restore), but keep the old volume as the rollback until the first off-site copy job completes. Scheduled backups are copied; on-demand ones are not. To copy without waiting for the schedule, use the recovery point of the restored volume from those checks, not the one from step 4, whose key the backup account cannot use. `<offsite-vault>` is the Off-site vault under [Where the copies are](#where-the-copies-are).

   ```sh
   aws backup start-copy-job --region <region> --source-backup-vault-name <name>-backup \
     --recovery-point-arn <recovery-point-arn> --lifecycle DeleteAfterDays=<days> \
     --destination-backup-vault-arn arn:aws:backup:<backup_region>:<backup_account>:backup-vault:<offsite-vault> \
     --iam-role-arn arn:aws:iam::<account>:role/<name>-backup
   aws backup describe-copy-job --region <region> --copy-job-id <copy-job-id> \
     --query 'CopyJob.[State,StatusMessage]'
   ```

To abort or roll back, take the key and alias out of state, because `prevent_destroy` refuses to destroy them:

```sh
terraform state rm 'module.<module>.module.data_volume.aws_kms_key.data[0]' \
  'module.<module>.module.data_volume.aws_kms_alias.data[0]'
```

Set the mode back to `local`. State must hold a data volume before any apply, or Terraform creates a blank one: if `terraform state list` shows none, import `<volume-id>`. If state holds the restored volume, [put the old volume into service](#put-the-volume-into-service); otherwise follow steps 3 and 4 there. Then delete the restored volume, the alias and the key by hand.

## Copy back

Copy a recovery point from the replica or off-site vault into the local vault, then [restore the local copy](#restore-the-local-copy) from it. Run the command with the credentials of the account that holds the copy. If the local vault no longer exists, apply the root first to recreate it and its policy.

```sh
aws backup start-copy-job --region <backup_region> \
  --source-backup-vault-name <source-vault> \
  --recovery-point-arn <recovery-point-arn> \
  --destination-backup-vault-arn arn:aws:backup:<region>:<account>:backup-vault:<name>-backup \
  --iam-role-arn <role-arn> \
  --lifecycle DeleteAfterDays=<days>
aws backup describe-copy-job --region <backup_region> --copy-job-id <copy-job-id> \
  --query 'CopyJob.[State,StatusMessage,DestinationRecoveryPointArn]'
```

| Source | `<role-arn>` |
|---|---|
| Replica | `arn:aws:iam::<account>:role/<name>-backup` |
| Off-site | the `restore_role_arn` output of the root that applies keel's `backup-vault-account` |

A copy from the backup account to the workload account can take 4 to 6 hours and shows `CREATED` with no status message for most of it. Do not delete the destination vault while the job is queued.

## Restore where the copy lives

AWS Backup cannot restore across accounts, so an off-site copy is restored inside the backup account. This needs no workload credentials. Use any availability zone, the `restore_role_arn` role and the off-site vault:

```sh
metadata="$(aws backup get-recovery-point-restore-metadata --region <backup_region> \
  --backup-vault-name <source-vault> --recovery-point-arn <recovery-point-arn> \
  --query RestoreMetadata --output json |
  jq -c '. + {availabilityZone: "<zone>"}')"
aws backup start-restore-job --region <backup_region> \
  --recovery-point-arn <recovery-point-arn> --iam-role-arn <role-arn> \
  --resource-type EBS --metadata "$metadata"
```

For a `cross_region` replica, use the replica vault, the `<name>-backup` role and the workload credentials.

To rebuild, snapshot the restored volume and apply a new deployment, in the same account and region, with `data_volume_snapshot_id` set to the snapshot. Moving the snapshot to a third account also needs a customer-managed key that account can use and a snapshot share, which this page does not cover.

```sh
aws ec2 create-snapshot --region <backup_region> --volume-id <restored-volume-id> \
  --description "disaster rebuild source"
aws ec2 wait snapshot-completed --region <backup_region> --snapshot-ids <snapshot-id>
```

## After a restore

- Sign in and open a document.
- Start a backup and confirm that it completes:

  ```sh
  aws backup start-backup-job --region <region> --backup-vault-name <name>-backup \
    --lifecycle DeleteAfterDays=<days> \
    --resource-arn arn:aws:ec2:<region>:<account>:volume/<restored-volume-id> \
    --iam-role-arn arn:aws:iam::<account>:role/<name>-backup
  ```

- Keep the old volume a few days as a rollback, then delete it.

A restore job that reports `COMPLETED` proves that AWS Backup produced a volume, not that its contents are right. Only signing in and opening documents shows that.

"""Reconciles the CloudFront distribution against the ASG's running instance.

The instance runs in an ASG of 1 on Spot, so its ARN changes on every Spot
reclaim or instance refresh -- and unlike an EIP, a VPC origin has no
mechanism of its own for following a replacement instance. This is the
zero-IPv4 stand-in for the EIP re-association a user_data script would do if
the instance still had a public IP to reassign.

Triggered by the instance's launch event for a fast repoint, and by a
1-minute schedule (repoint_lambda.tf) that self-heals from any failure the
event run left behind: a one-shot event handler alone would leave the
distribution stuck on a dead origin until the next instance replacement. Each
run is cheap when nothing has changed (a handful of read-only calls).

Runs are serialized by a lock (see _acquire_lock): a run takes minutes, so
without it every trigger that fires meanwhile repeats the same repoint and
races it on UpdateDistribution (PreconditionFailed). A trigger that finds the
lock held leaves a pending mark and exits; the holder makes one more pass
before releasing, and the schedule covers anything else.

CloudFront's UpdateVpcOrigin refuses to change a VPC origin's target ARN
while any distribution still references that origin
(CannotUpdateEntityWhileInUse), so this can't edit an existing VPC origin in
place. Instead, when the target has changed, it creates a new VPC origin
pointed at the new instance, repoints the distribution at it, waits for that
to deploy, then deletes the old one -- the same create-before-destroy shape
vpc_origin.tf uses for a full VPC-origin replacement, run out of band by this
Lambda instead of by Terraform.

After every distribution update, and on the unchanged path when they differ,
the live VPC origin id is published to the SSM parameter named in
VPC_ORIGIN_PARAMETER. Terraform's distribution reads that parameter, so it
never reverts an origin this Lambda moved (vpc_origin.tf, cloudfront.tf).

CreateVpcOrigin also authorizes the caller against the origin's target
itself, requiring ec2:DescribeInstances, ec2:DescribeInternetGateways,
elasticloadbalancing:DescribeLoadBalancers, and
elasticloadbalancing:DescribeListeners in addition to the cloudfront:*
actions -- true even for an EC2-instance target, not just an ALB/NLB one.
Missing any of these produces a bare AccessDenied with no other symptom (see
repoint_lambda.tf's IAM policy).

It never touches a VPC origin this Lambda didn't create itself: only names
starting with "<NAME>-i-" (see _new_origin_name) are swept. Terraform's
tracked VPC origin only seeds the SSM parameter, then sits unreferenced and
free after the first repoint.
"""

import datetime
import json
import os
import time
import uuid

import boto3

NAME = os.environ["NAME"]
REGION = os.environ["REGION"]
ACCOUNT_ID = os.environ["ACCOUNT_ID"]
DISTRIBUTION_ID = os.environ["DISTRIBUTION_ID"]
ORIGIN_ID = os.environ["ORIGIN_ID"]
VPC_ORIGIN_PARAMETER = os.environ["VPC_ORIGIN_PARAMETER"]
LOCK_PARAMETER = os.environ["LOCK_PARAMETER"]

# Set by a run that finds the lock held, so the holder makes one more pass
# before releasing: the event that run carried (a replacement entering
# running) may have arrived after the holder looked at the instance.
PENDING_PARAMETER = os.environ["PENDING_PARAMETER"]

# CloudFront's own deploy times dominate here (a VPC origin took ~2 minutes
# to reach Deployed in practice; AWS documents 15 minutes as the worst
# case). The VPC origin wait plus the distribution wait run sequentially and
# must sum to less than the Lambda's timeout (repoint_lambda.tf;
# test_repoint.py asserts it). A run that exceeds its budget gives up and the
# next scheduled tick resumes from the origin it created, found by name.
VPC_ORIGIN_DEPLOY_BUDGET_SECONDS = 270
DISTRIBUTION_DEPLOY_BUDGET_SECONDS = 240
POLL_INTERVAL_SECONDS = 5

# The running event can fire before the instance shows in DescribeInstances
# with its tags, so an event-triggered run looks again for this long instead
# of giving up (it counts toward the Lambda's timeout like the deploy waits).
INSTANCE_LOOKUP_SECONDS = 90
INSTANCE_LOOKUP_INTERVAL_SECONDS = 5

# Longer than the Lambda's timeout (repoint_lambda.tf; test_repoint.py asserts
# it), so a held lock always belongs to a live run or a dead one, and a dead
# run's lock expires on its own.
LOCK_TTL_SECONDS = 960

# An unreferenced origin younger than this may belong to a concurrent run
# that has not attached it yet, so the sweep leaves it alone. Exceeds the
# Lambda's timeout, the longest a run can hold one.
SWEEP_GRACE_SECONDS = 960

cloudfront = boto3.client("cloudfront")
ec2 = boto3.client("ec2")
ssm = boto3.client("ssm")


def _wait_deployed(get_status, budget_seconds):
    deadline = time.monotonic() + budget_seconds
    status = get_status()
    while status != "Deployed" and time.monotonic() < deadline:
        time.sleep(POLL_INTERVAL_SECONDS)
        status = get_status()
    return status


def _running_instance():
    # Mirrors the aws_instances filter in vpc_origin.tf. Newest launch wins
    # if a replacement briefly leaves two instances running.
    reservations = ec2.describe_instances(
        Filters=[
            {"Name": "tag:Project", "Values": [NAME]},
            {"Name": "instance-state-name", "Values": ["running"]},
        ]
    )["Reservations"]
    instances = [i for r in reservations for i in r["Instances"]]
    if not instances:
        return None
    return max(instances, key=lambda i: i["LaunchTime"])


def _new_origin_name(instance_id):
    # Every EC2 instance id starts with "i-", so _sweep_leaked_origins'
    # f"{NAME}-i-" prefix filter catches every name generated here.
    return f"{NAME}-{instance_id}"


def _find_vpc_origin_id_by_name(name):
    # No boto3 paginator exists for list_vpc_origins. IsTruncated/NextMarker
    # are documented as always present but come back absent (not merely
    # false/empty) on an untruncated response in practice, so check with
    # .get() rather than trust the documented shape.
    kwargs = {}
    while True:
        page = cloudfront.list_vpc_origins(**kwargs)
        for item in page["VpcOriginList"]["Items"]:
            if item["Name"] == name:
                return item["Id"]
        if not page["VpcOriginList"].get("IsTruncated"):
            return None
        kwargs["Marker"] = page["VpcOriginList"]["NextMarker"]


def _origin(distribution_config):
    return next(
        (
            o
            for o in distribution_config["Origins"]["Items"]
            if o["Id"] == ORIGIN_ID and "VpcOriginConfig" in o
        ),
        None,
    )


def _domain_name_stale(distribution_config, private_dns):
    origin = _origin(distribution_config)
    return (
        bool(private_dns)
        and origin is not None
        and origin.get("DomainName") != private_dns
    )


def _sweep_leaked_origins(keep_vpc_origin_id):
    """Delete any per-instance origin the distribution no longer references.

    Called from every path through handler(), not just after a repoint: a
    delete attempt can lose to CannotDeleteEntityWhileInUse (the origin was
    still Deploying), EntityNotFound, InvalidIfMatchVersion or
    PreconditionFailed (a concurrent sweep got there first), or IllegalDelete
    (overlapping invocations racing the same origin: one invocation's delete
    moves it out of a deletable state before a second, concurrent
    invocation's own delete attempt on the same id reaches CloudFront) or be
    skipped outright (repointed-pending-deploy), and the next tick may take
    the unchanged fast path indefinitely afterward. Sweeping unconditionally
    is what makes cleanup eventually consistent.
    """
    kwargs = {}
    now = datetime.datetime.now(datetime.UTC)
    while True:
        page = cloudfront.list_vpc_origins(**kwargs)
        for item in page["VpcOriginList"]["Items"]:
            if item["Id"] == keep_vpc_origin_id or not item["Name"].startswith(
                f"{NAME}-i-"
            ):
                continue
            if (now - item["LastModifiedTime"]).total_seconds() < SWEEP_GRACE_SECONDS:
                continue
            try:
                etag = cloudfront.get_vpc_origin(Id=item["Id"])["ETag"]
                cloudfront.delete_vpc_origin(Id=item["Id"], IfMatch=etag)
                print(
                    json.dumps(
                        {"action": "swept-leaked-origin", "vpc_origin_id": item["Id"]}
                    )
                )
            except (
                cloudfront.exceptions.CannotDeleteEntityWhileInUse,
                cloudfront.exceptions.IllegalDelete,
                cloudfront.exceptions.EntityNotFound,
                cloudfront.exceptions.InvalidIfMatchVersion,
                cloudfront.exceptions.PreconditionFailed,
            ):
                pass
        if not page["VpcOriginList"].get("IsTruncated"):
            return
        kwargs["Marker"] = page["VpcOriginList"]["NextMarker"]


def _repoint_origin(dist_config, new_arn, new_instance_id):
    """Reconcile the origin against dist_config (read-only -- the caller
    applies the result to a freshly-fetched config before writing) and return
    the VPC origin id it should end up referenced by, or None if the origin
    isn't present in dist_config at all.

    Never raises. Every failure -- an unreachable VPC origin, a failed create,
    a deploy timeout -- is caught, logged, and treated as "leave the origin on
    whatever it already had"; the next scheduled tick retries.
    """
    origin = _origin(dist_config)
    if origin is None:
        print(json.dumps({"action": "origin-missing", "origin_id": ORIGIN_ID}))
        return None

    current_vpc_origin_id = origin["VpcOriginConfig"]["VpcOriginId"]
    try:
        current = cloudfront.get_vpc_origin(Id=current_vpc_origin_id)
        current_arn = current["VpcOrigin"]["VpcOriginEndpointConfig"]["Arn"]
    except Exception as exc:  # noqa: BLE001 -- see docstring: never raise out of here
        print(json.dumps({"action": "get-vpc-origin-failed", "error": str(exc)}))
        return current_vpc_origin_id

    if current_arn == new_arn:
        return current_vpc_origin_id

    new_name = _new_origin_name(new_instance_id)
    try:
        new_vpc_origin_id = _find_vpc_origin_id_by_name(new_name)
        if new_vpc_origin_id is None:
            new_config = dict(current["VpcOrigin"]["VpcOriginEndpointConfig"])
            new_config["Name"] = new_name
            new_config["Arn"] = new_arn
            created = cloudfront.create_vpc_origin(VpcOriginEndpointConfig=new_config)
            new_vpc_origin_id = created["VpcOrigin"]["Id"]

        status = _wait_deployed(
            lambda: cloudfront.get_vpc_origin(Id=new_vpc_origin_id)["VpcOrigin"][
                "Status"
            ],
            VPC_ORIGIN_DEPLOY_BUDGET_SECONDS,
        )
        if status != "Deployed":
            raise TimeoutError(
                f"VPC origin {new_vpc_origin_id} did not reach Deployed (status={status})"
            )
    except Exception as exc:  # noqa: BLE001
        print(json.dumps({"action": "repoint-failed", "error": str(exc)}))
        return current_vpc_origin_id

    print(
        json.dumps(
            {
                "action": "repointed",
                "old_vpc_origin_id": current_vpc_origin_id,
                "new_vpc_origin_id": new_vpc_origin_id,
                "new_arn": new_arn,
            }
        )
    )
    return new_vpc_origin_id


def _publish_vpc_origin_id(vpc_origin_id):
    if vpc_origin_id is None:
        return
    try:
        stored = ssm.get_parameter(Name=VPC_ORIGIN_PARAMETER)["Parameter"]["Value"]
    except ssm.exceptions.ParameterNotFound:
        return
    if stored != vpc_origin_id:
        ssm.put_parameter(
            Name=VPC_ORIGIN_PARAMETER,
            Value=vpc_origin_id,
            Type="String",
            Overwrite=True,
        )
        print(
            json.dumps({"action": "published-origin-id", "vpc_origin_id": vpc_origin_id})
        )


def _lock_value():
    return f"{time.time() + LOCK_TTL_SECONDS:.0f} {uuid.uuid4().hex}"


def _lock_expired():
    try:
        held = ssm.get_parameter(Name=LOCK_PARAMETER)["Parameter"]["Value"]
    except ssm.exceptions.ParameterNotFound:
        return True
    return float(held.split()[0]) <= time.time()


def _acquire_lock():
    """Return this run's lock value, or None if another run holds the lock.

    An SSM parameter has no conditional write other than Overwrite=False,
    which makes creating it atomic. Taking over an expired lock (a run that
    died holding it) is a last-writer-wins overwrite confirmed by reading it
    back; that race needs two runs to start after the same expiry, and a lost
    one only repeats the idempotent reconcile.
    """
    value = _lock_value()
    try:
        ssm.put_parameter(
            Name=LOCK_PARAMETER, Value=value, Type="String", Overwrite=False
        )
        return value
    except ssm.exceptions.ParameterAlreadyExists:
        pass
    if not _lock_expired():
        return None
    ssm.put_parameter(Name=LOCK_PARAMETER, Value=value, Type="String", Overwrite=True)
    held = ssm.get_parameter(Name=LOCK_PARAMETER)["Parameter"]["Value"]
    return value if held == value else None


def _release_lock(value):
    try:
        held = ssm.get_parameter(Name=LOCK_PARAMETER)["Parameter"]["Value"]
        if held == value:
            ssm.delete_parameter(Name=LOCK_PARAMETER)
    except ssm.exceptions.ParameterNotFound:
        pass


def _mark_pending():
    ssm.put_parameter(
        Name=PENDING_PARAMETER, Value=_lock_value(), Type="String", Overwrite=True
    )


def _take_pending():
    try:
        ssm.delete_parameter(Name=PENDING_PARAMETER)
    except ssm.exceptions.ParameterNotFound:
        return False
    return True


def _event_is_instance_running(event):
    return event.get("source") == "aws.ec2"


def _wait_for_instance():
    for _ in range(INSTANCE_LOOKUP_SECONDS // INSTANCE_LOOKUP_INTERVAL_SECONDS):
        if _running_instance() is not None:
            return
        time.sleep(INSTANCE_LOOKUP_INTERVAL_SECONDS)


def handler(event, context):
    if _event_is_instance_running(event):
        _wait_for_instance()
    lock = _acquire_lock()
    if lock is None:
        _mark_pending()
        print(json.dumps({"action": "lock-held"}))
        return
    try:
        _reconcile()
        if _take_pending():
            print(json.dumps({"action": "pending-pass"}))
            _reconcile()
    finally:
        _release_lock(lock)


def _reconcile():
    instance = _running_instance()
    if instance is None:
        print(json.dumps({"action": "no-running-instance"}))
        return
    instance_id = instance["InstanceId"]
    private_dns = instance["PrivateDnsName"]

    new_arn = f"arn:aws:ec2:{REGION}:{ACCOUNT_ID}:instance/{instance_id}"

    dist = cloudfront.get_distribution_config(Id=DISTRIBUTION_ID)
    dist_config = dist["DistributionConfig"]
    origin = _origin(dist_config)
    orig_id = origin["VpcOriginConfig"]["VpcOriginId"] if origin else None

    resolved_id = _repoint_origin(dist_config, new_arn, instance_id)

    if resolved_id == orig_id and not _domain_name_stale(dist_config, private_dns):
        # Fast path: nothing to write. Sweep still runs -- see
        # _sweep_leaked_origins' docstring for why that must not be
        # conditional on a repoint having happened.
        _sweep_leaked_origins(resolved_id)
        _publish_vpc_origin_id(resolved_id)
        print(
            json.dumps(
                {"action": "unchanged", "vpc_origin_id": resolved_id, "arn": new_arn}
            )
        )
        return

    # Re-fetch immediately before writing, and apply the resolved id to THIS
    # fresh copy rather than the one read at the top: the create-and-wait can
    # take minutes, and an overlapping run may have already moved the
    # distribution in the meantime.
    fresh = cloudfront.get_distribution_config(Id=DISTRIBUTION_ID)
    fresh_config = fresh["DistributionConfig"]
    fresh_origin = _origin(fresh_config)
    if fresh_origin is not None:
        # Not used for routing, but CloudFront's guidance for an EC2 target is
        # the instance's private DNS name. Terraform ignores the origin block
        # (cloudfront.tf), so it never reverts this.
        if private_dns:
            fresh_origin["DomainName"] = private_dns
        if resolved_id is not None:
            fresh_origin["VpcOriginConfig"]["VpcOriginId"] = resolved_id

    cloudfront.update_distribution(
        Id=DISTRIBUTION_ID, IfMatch=fresh["ETag"], DistributionConfig=fresh_config
    )
    _publish_vpc_origin_id(resolved_id)

    status = _wait_deployed(
        lambda: cloudfront.get_distribution(Id=DISTRIBUTION_ID)["Distribution"][
            "Status"
        ],
        DISTRIBUTION_DEPLOY_BUDGET_SECONDS,
    )
    if status != "Deployed":
        # The repoint already took effect (CloudFront serves the new origin
        # before the distribution's Status flips back to Deployed); the next
        # scheduled tick sweeps once deploy catches up.
        print(
            json.dumps({"action": "repointed-pending-deploy", "vpc_origin_id": resolved_id})
        )
        return

    _sweep_leaked_origins(resolved_id)
    print(
        json.dumps(
            {"action": "repointed", "vpc_origin_id": resolved_id, "new_arn": new_arn}
        )
    )

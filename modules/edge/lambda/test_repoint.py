import copy
import datetime
import pathlib
import re
import time

import pytest

VPC_ORIGIN = "/cryptpad/edge/vpc-origin"
LOCK = "/cryptpad/edge/repoint-lock"
PENDING = "/cryptpad/edge/repoint-pending"
ENV = {
    "NAME": "cryptpad",
    "REGION": "us-east-1",
    "ACCOUNT_ID": "123456789012",
    "DISTRIBUTION_ID": "EDIST",
    "ORIGIN_ID": "cryptpad",
    "VPC_ORIGIN_PARAMETER": VPC_ORIGIN,
    "LOCK_PARAMETER": LOCK,
    "PENDING_PARAMETER": PENDING,
    "AWS_DEFAULT_REGION": "us-east-1",
}
INSTANCE = "i-0abc"
OLD_ARN = "arn:aws:ec2:us-east-1:123456789012:instance/i-0old"
DNS = "ip-10-20-0-79.ec2.internal"
OLD_DNS = "ip-10-20-0-198.ec2.internal"
ARN = f"arn:aws:ec2:us-east-1:123456789012:instance/{INSTANCE}"


@pytest.fixture
def repoint(monkeypatch):
    for key, value in ENV.items():
        monkeypatch.setenv(key, value)
    import repoint

    return repoint


class ParameterNotFound(Exception):
    pass


class ParameterAlreadyExists(Exception):
    pass


class FakeSsm:
    class exceptions:
        ParameterNotFound = ParameterNotFound
        ParameterAlreadyExists = ParameterAlreadyExists

    def __init__(self, values):
        self.values = dict(values)
        self.puts = []

    def get_parameter(self, Name):
        if Name not in self.values:
            raise ParameterNotFound()
        return {"Parameter": {"Value": self.values[Name]}}

    def put_parameter(self, Name, Value, Type, Overwrite):
        assert Type == "String"
        if not Overwrite and Name in self.values:
            raise ParameterAlreadyExists()
        self.values[Name] = Value
        if Name not in (LOCK, PENDING):
            self.puts.append((Name, Value))

    def delete_parameter(self, Name):
        if Name not in self.values:
            raise ParameterNotFound()
        del self.values[Name]


class FakeCloudFront:
    class exceptions:
        CannotDeleteEntityWhileInUse = type(
            "CannotDeleteEntityWhileInUse", (Exception,), {}
        )
        IllegalDelete = type("IllegalDelete", (Exception,), {})
        EntityNotFound = type("EntityNotFound", (Exception,), {})
        InvalidIfMatchVersion = type("InvalidIfMatchVersion", (Exception,), {})
        PreconditionFailed = type("PreconditionFailed", (Exception,), {})

    def __init__(self, vpc_origin_id, arn, instance=INSTANCE, domain=DNS):
        self.config = {
            "Origins": {
                "Items": [
                    {
                        "Id": "cryptpad",
                        "DomainName": domain,
                        "VpcOriginConfig": {"VpcOriginId": vpc_origin_id},
                    },
                ]
            }
        }
        self.origins = {
            vpc_origin_id: {
                "Name": f"cryptpad-{instance}",
                "Arn": arn,
                "Status": "Deployed",
            }
        }
        self.updates = 0
        self.modified = {}
        self.vanished = set()

    def get_distribution_config(self, Id):
        return {"DistributionConfig": copy.deepcopy(self.config), "ETag": "e"}

    def update_distribution(self, Id, IfMatch, DistributionConfig):
        self.config = DistributionConfig
        self.updates += 1

    def get_distribution(self, Id):
        return {"Distribution": {"Status": "Deployed"}}

    def get_vpc_origin(self, Id):
        if Id in self.vanished:
            raise self.exceptions.EntityNotFound()
        o = self.origins[Id]
        return {
            "ETag": "e",
            "VpcOrigin": {
                "Status": o["Status"],
                "VpcOriginEndpointConfig": {"Name": o["Name"], "Arn": o["Arn"]},
            },
        }

    def create_vpc_origin(self, VpcOriginEndpointConfig):
        vid = "vo_new_" + VpcOriginEndpointConfig["Name"]
        self.origins[vid] = {
            "Name": VpcOriginEndpointConfig["Name"],
            "Arn": VpcOriginEndpointConfig["Arn"],
            "Status": "Deployed",
        }
        return {"VpcOrigin": {"Id": vid}}

    def list_vpc_origins(self, **kwargs):
        long_ago = datetime.datetime(2020, 1, 1, tzinfo=datetime.UTC)
        items = [
            {
                "Id": vid,
                "Name": o["Name"],
                "LastModifiedTime": self.modified.get(vid, long_ago),
            }
            for vid, o in self.origins.items()
        ]
        return {"VpcOriginList": {"Items": items}}

    def delete_vpc_origin(self, Id, IfMatch):
        del self.origins[Id]


def install(monkeypatch, repoint, cloudfront, ssm):
    monkeypatch.setattr(repoint, "cloudfront", cloudfront)
    monkeypatch.setattr(repoint, "ssm", ssm)
    monkeypatch.setattr(
        repoint,
        "_running_instance",
        lambda: {"InstanceId": INSTANCE, "PrivateDnsName": DNS},
    )


def stale_cloudfront():
    return FakeCloudFront("vo_old", OLD_ARN, instance="i-0old", domain=OLD_DNS)


def replacement(monkeypatch, repoint, ssm):
    cloudfront = stale_cloudfront()
    install(monkeypatch, repoint, cloudfront, ssm)
    return cloudfront


def origin_domain(cloudfront):
    return cloudfront.config["Origins"]["Items"][0]["DomainName"]


def origin_vpc_id(cloudfront):
    return cloudfront.config["Origins"]["Items"][0]["VpcOriginConfig"]["VpcOriginId"]


def test_replacement_creates_repoints_deletes_old_and_publishes(monkeypatch, repoint):
    ssm = FakeSsm({VPC_ORIGIN: "vo_old"})
    cloudfront = replacement(monkeypatch, repoint, ssm)

    repoint.handler({}, None)

    assert cloudfront.updates == 1
    assert origin_vpc_id(cloudfront) == "vo_new_cryptpad-i-0abc"
    assert origin_domain(cloudfront) == DNS
    assert list(cloudfront.origins) == ["vo_new_cryptpad-i-0abc"]
    assert ssm.values == {VPC_ORIGIN: "vo_new_cryptpad-i-0abc"}


def test_a_created_origin_that_never_deploys_leaves_the_distribution_alone(
    monkeypatch, repoint
):
    ssm = FakeSsm({VPC_ORIGIN: "vo_old"})
    cloudfront = FakeCloudFront("vo_old", OLD_ARN, instance="i-0old", domain=DNS)
    install(monkeypatch, repoint, cloudfront, ssm)
    create = cloudfront.create_vpc_origin

    def create_in_progress(VpcOriginEndpointConfig):
        created = create(VpcOriginEndpointConfig)
        cloudfront.origins[created["VpcOrigin"]["Id"]]["Status"] = "Deploying"
        return created

    cloudfront.create_vpc_origin = create_in_progress
    monkeypatch.setattr(repoint, "VPC_ORIGIN_DEPLOY_BUDGET_SECONDS", 0)

    repoint.handler({}, None)

    assert cloudfront.updates == 0
    assert origin_vpc_id(cloudfront) == "vo_old"
    assert "vo_old" in cloudfront.origins
    assert ssm.values == {VPC_ORIGIN: "vo_old"}


def test_fast_path_rewrites_a_stale_domain_name(monkeypatch, repoint):
    cloudfront = FakeCloudFront("vo_cur", ARN, domain=OLD_DNS)
    install(monkeypatch, repoint, cloudfront, FakeSsm({}))

    repoint.handler({}, None)

    assert cloudfront.updates == 1
    assert origin_domain(cloudfront) == DNS
    assert origin_vpc_id(cloudfront) == "vo_cur"


def test_unchanged_makes_no_writes(monkeypatch, repoint):
    cloudfront = FakeCloudFront("vo_cur", ARN)
    ssm = FakeSsm({VPC_ORIGIN: "vo_cur"})
    install(monkeypatch, repoint, cloudfront, ssm)

    repoint.handler({}, None)

    assert cloudfront.updates == 0
    assert list(cloudfront.origins) == ["vo_cur"]
    assert ssm.puts == []


def test_unchanged_path_syncs_a_differing_parameter(monkeypatch, repoint):
    cloudfront = FakeCloudFront("vo_cur", ARN)
    ssm = FakeSsm({VPC_ORIGIN: "vo_stale"})
    install(monkeypatch, repoint, cloudfront, ssm)

    repoint.handler({}, None)

    assert cloudfront.updates == 0
    assert ssm.values == {VPC_ORIGIN: "vo_cur"}


def test_unchanged_path_skips_a_missing_parameter(monkeypatch, repoint):
    cloudfront = FakeCloudFront("vo_cur", ARN)
    ssm = FakeSsm({})
    install(monkeypatch, repoint, cloudfront, ssm)

    repoint.handler({}, None)

    assert ssm.values == {}


def test_no_running_instance_is_a_no_op(monkeypatch, repoint):
    cloudfront = stale_cloudfront()
    ssm = FakeSsm({VPC_ORIGIN: "vo_old"})
    install(monkeypatch, repoint, cloudfront, ssm)
    monkeypatch.setattr(repoint, "_running_instance", lambda: None)

    repoint.handler({}, None)

    assert cloudfront.updates == 0
    assert list(cloudfront.origins) == ["vo_old"]
    assert ssm.puts == []
    assert LOCK not in ssm.values


def leaked_origin(cloudfront, vid, modified=None, name="cryptpad-i-0leak"):
    cloudfront.origins[vid] = {"Name": name, "Arn": ARN, "Status": "Deployed"}
    if modified is not None:
        cloudfront.modified[vid] = modified


def test_sweep_deletes_an_old_unreferenced_origin(monkeypatch, repoint):
    cloudfront = FakeCloudFront("vo_cur", ARN)
    leaked_origin(cloudfront, "vo_leak")
    install(monkeypatch, repoint, cloudfront, FakeSsm({}))

    repoint.handler({}, None)

    assert "vo_leak" not in cloudfront.origins
    assert "vo_cur" in cloudfront.origins


def test_sweep_leaves_origins_it_did_not_create(monkeypatch, repoint):
    cloudfront = FakeCloudFront("vo_cur", ARN)
    leaked_origin(cloudfront, "vo_other", name="someone-else-i-0abc")
    leaked_origin(cloudfront, "vo_seed", name="cryptpad")
    install(monkeypatch, repoint, cloudfront, FakeSsm({}))

    repoint.handler({}, None)

    assert "vo_other" in cloudfront.origins
    assert "vo_seed" in cloudfront.origins


def test_sweep_spares_an_origin_a_concurrent_run_may_still_attach(monkeypatch, repoint):
    cloudfront = FakeCloudFront("vo_cur", ARN)
    just_now = datetime.datetime.now(datetime.UTC)
    leaked_origin(cloudfront, "vo_fresh", modified=just_now)
    install(monkeypatch, repoint, cloudfront, FakeSsm({}))

    repoint.handler({}, None)

    assert "vo_fresh" in cloudfront.origins


@pytest.mark.parametrize("error", ["EntityNotFound", "InvalidIfMatchVersion"])
def test_sweep_tolerates_an_origin_deleted_underneath_it(monkeypatch, repoint, error):
    cloudfront = FakeCloudFront("vo_cur", ARN)
    leaked_origin(cloudfront, "vo_gone")
    leaked_origin(cloudfront, "vo_other")
    raised = getattr(cloudfront.exceptions, error)

    def racing_delete(Id, IfMatch):
        if Id == "vo_gone":
            raise raised()
        del cloudfront.origins[Id]

    cloudfront.delete_vpc_origin = racing_delete
    install(monkeypatch, repoint, cloudfront, FakeSsm({}))

    repoint.handler({}, None)

    assert "vo_other" not in cloudfront.origins


def test_sweep_tolerates_an_origin_that_vanishes_before_its_etag_read(
    monkeypatch, repoint
):
    cloudfront = FakeCloudFront("vo_cur", ARN)
    leaked_origin(cloudfront, "vo_gone")
    cloudfront.vanished.add("vo_gone")
    install(monkeypatch, repoint, cloudfront, FakeSsm({}))

    repoint.handler({}, None)


def lambda_timeout():
    tf = pathlib.Path(__file__).parent.parent.joinpath("repoint_lambda.tf").read_text()
    return int(re.search(r"^\s*timeout\s*=\s*(\d+)", tf, re.MULTILINE).group(1))


def test_worst_case_waits_fit_in_the_lambda_timeout(repoint):
    worst_case = (
        repoint.VPC_ORIGIN_DEPLOY_BUDGET_SECONDS
        + repoint.DISTRIBUTION_DEPLOY_BUDGET_SECONDS
        + repoint.INSTANCE_LOOKUP_SECONDS
    )

    assert worst_case < lambda_timeout()


def test_lock_outlives_the_lambda_timeout(repoint):
    assert repoint.LOCK_TTL_SECONDS > lambda_timeout()
    assert repoint.SWEEP_GRACE_SECONDS > lambda_timeout()


def test_instance_without_a_private_dns_name_still_repoints_and_keeps_domain(
    monkeypatch, repoint
):
    cloudfront = stale_cloudfront()
    install(monkeypatch, repoint, cloudfront, FakeSsm({VPC_ORIGIN: "vo_old"}))
    monkeypatch.setattr(
        repoint,
        "_running_instance",
        lambda: {"InstanceId": INSTANCE, "PrivateDnsName": ""},
    )

    repoint.handler({}, None)

    assert cloudfront.updates == 1
    assert origin_domain(cloudfront) == OLD_DNS
    assert origin_vpc_id(cloudfront) == "vo_new_cryptpad-i-0abc"


def held_until(seconds_from_now):
    return f"{time.time() + seconds_from_now:.0f} someone-else"


def test_overlapping_invocations_update_the_distribution_once(monkeypatch, repoint):
    ssm = FakeSsm({VPC_ORIGIN: "vo_old"})
    cloudfront = replacement(monkeypatch, repoint, ssm)
    create = cloudfront.create_vpc_origin
    overlapping = []
    firing = []

    def create_while_a_tick_fires(VpcOriginEndpointConfig):
        # The next scheduled invocation starts while this one waits on CloudFront.
        if not firing:
            firing.append(True)
            overlapping.append(repoint.handler({}, None))
            firing.clear()
        return create(VpcOriginEndpointConfig)

    cloudfront.create_vpc_origin = create_while_a_tick_fires

    repoint.handler({}, None)

    assert cloudfront.updates == 1
    assert overlapping == [None]
    assert LOCK not in ssm.values
    assert PENDING not in ssm.values


def counted_reconcile(monkeypatch, repoint):
    passes = []
    reconcile = repoint._reconcile
    monkeypatch.setattr(
        repoint, "_reconcile", lambda: (passes.append(1), reconcile())[1]
    )
    return passes


def test_event_during_a_run_gets_exactly_one_more_pass(monkeypatch, repoint):
    ssm = FakeSsm({VPC_ORIGIN: "vo_old"})
    cloudfront = replacement(monkeypatch, repoint, ssm)
    passes = counted_reconcile(monkeypatch, repoint)
    create = cloudfront.create_vpc_origin
    fired = []

    def create_while_an_event_fires(VpcOriginEndpointConfig):
        if not fired:
            fired.append(True)
            repoint.handler({}, None)
        return create(VpcOriginEndpointConfig)

    cloudfront.create_vpc_origin = create_while_an_event_fires

    repoint.handler({}, None)

    assert len(passes) == 2
    assert cloudfront.updates == 1


def test_a_run_nobody_interrupted_makes_one_pass(monkeypatch, repoint):
    replacement(monkeypatch, repoint, FakeSsm({VPC_ORIGIN: "vo_old"}))
    passes = counted_reconcile(monkeypatch, repoint)

    repoint.handler({}, None)

    assert len(passes) == 1


def test_invocation_exits_while_another_holds_the_lock(monkeypatch, repoint):
    ssm = FakeSsm({VPC_ORIGIN: "vo_old", LOCK: held_until(60)})
    cloudfront = replacement(monkeypatch, repoint, ssm)

    repoint.handler({}, None)

    assert cloudfront.updates == 0
    assert ssm.values[LOCK].endswith("someone-else")
    assert PENDING in ssm.values
    assert ssm.values[VPC_ORIGIN] == "vo_old"


def test_invocation_takes_over_an_expired_lock(monkeypatch, repoint):
    ssm = FakeSsm({VPC_ORIGIN: "vo_old", LOCK: held_until(-1)})
    cloudfront = replacement(monkeypatch, repoint, ssm)

    repoint.handler({}, None)

    assert cloudfront.updates == 1
    assert LOCK not in ssm.values


def test_lock_is_released_when_the_run_fails(monkeypatch, repoint):
    ssm = FakeSsm({VPC_ORIGIN: "vo_old"})
    cloudfront = replacement(monkeypatch, repoint, ssm)

    def fail(**kwargs):
        raise RuntimeError("boom")

    cloudfront.update_distribution = fail

    with pytest.raises(RuntimeError):
        repoint.handler({}, None)

    assert LOCK not in ssm.values


RUNNING_EVENT = {
    "source": "aws.ec2",
    "detail-type": "EC2 Instance State-change Notification",
    "detail": {"instance-id": INSTANCE, "state": "running"},
}


def lookups(monkeypatch, repoint, results):
    """Replace the instance lookup with `results`, the last repeating."""
    calls = []

    def lookup():
        calls.append(1)
        return results[min(len(calls), len(results)) - 1]

    monkeypatch.setattr(repoint, "_running_instance", lookup)
    monkeypatch.setattr(repoint.time, "sleep", lambda seconds: None)
    return calls


def test_event_whose_instance_appears_late_makes_one_repoint(monkeypatch, repoint):
    ssm = FakeSsm({VPC_ORIGIN: "vo_old"})
    cloudfront = replacement(monkeypatch, repoint, ssm)
    instance = {"InstanceId": INSTANCE, "PrivateDnsName": DNS}
    calls = lookups(monkeypatch, repoint, [None, None, instance])

    repoint.handler(RUNNING_EVENT, None)

    assert cloudfront.updates == 1
    assert len(calls) >= 3
    assert LOCK not in ssm.values


def test_event_with_no_instance_gives_up_after_the_bound(monkeypatch, repoint):
    ssm = FakeSsm({VPC_ORIGIN: "vo_old"})
    cloudfront = replacement(monkeypatch, repoint, ssm)
    calls = lookups(monkeypatch, repoint, [None])

    repoint.handler(RUNNING_EVENT, None)

    attempts = (
        repoint.INSTANCE_LOOKUP_SECONDS // repoint.INSTANCE_LOOKUP_INTERVAL_SECONDS
    )
    assert len(calls) == attempts + 1
    assert cloudfront.updates == 0
    assert ssm.puts == []
    assert LOCK not in ssm.values


def test_poll_without_an_instance_does_not_wait(monkeypatch, repoint):
    replacement(monkeypatch, repoint, FakeSsm({}))
    calls = lookups(monkeypatch, repoint, [None])

    repoint.handler({"source": "aws.events"}, None)

    assert len(calls) == 1

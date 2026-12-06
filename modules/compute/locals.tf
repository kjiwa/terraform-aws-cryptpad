locals {
  architecture = "arm64"

  vcpu_min = 1

  # Replaces the one instance in place: the data volume attaches to one
  # instance at a time, so a second cannot overlap it. Shared with the AMI
  # updater's forced refresh.
  refresh_preferences = {
    min_healthy_percentage = 0
    max_healthy_percentage = 100
  }
}

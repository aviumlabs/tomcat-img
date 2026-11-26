# CHANGELOG

**2026-11-25**
Add `REMOTE_ADDR_ALLOW` environment variable to widen the Tomcat Manager `RemoteAddrValve`
allow list for cross-host access. Defaults to the loopback-only list (same as before),
so a single-container `docker run` is unaffected. Set it to a comma-separated list of
CIDRs/patterns (e.g. the Kubernetes pod CIDR, e.g. `10.42.0.0/16`) to allow other hosts
to reach the Manager text interface.

### CI
- Added a build/test pipeline (`.github/workflows/ci.yml`, `tests/build.sh`,
  `tests/run_tests.py`) that builds the image and runs unit tests for
  `entrypoint.sh` (valve allow-list and secret file permissions) and `deptools.py`
  (Manager URL resolution).

### Security
- `keystore.pass` (written on first Tomcat configuration) and `tomcat.conf` (written by
  `save_config`) are now created with `0o600` permissions instead of the default
  `0o664`. This prevents other users on the host from reading the keystore password
  and configuration from `/opt/secrets`.

**2026-11-22**
Add `HOSTNAME_FQDN` environment variable to override the Tomcat Host (virtual host) name, enabling
stable request routing in Kubernetes deployments. Defaults to `socket.getfqdn()` (the container hostname
in Docker, or the container ID in Kubernetes unless `-h` is passed).

**2026-11-21**
Add dynamic non-secure (HTTP) port `TC_NON_SECURE_PORT` (default 8090), configurable via env var.
Please not this changes the previous default non-secure port from 8080 to 8090.

**2026-11-08**
Update to Apache Tomcat v9.0.123

**2026-10-09**
Update to Apache Tomcat v9.0.122
Update to Apache Tomcat Native v2.0.16
Rename tomcat.config to tomcat.conf
Add pre-configuration copy of tomcat.conf to image.

**2026-09-02**
Update to Apache Tomcat v9.0.121

**2026-06-24**
Update base image to Alpine Linux 3.24
Update to Apache Tomcat v9.0.119
Update to Apache Tomcat Native v2.0.15 

**2026-05-23**
Add branch for Apache Tomcat v9.0.118

**2026-04-17**
Add branch for Apache Tomcat v9.0.117
Add branch for Apache Tomcat v9.0.116


**2026-02-15**

Add branch for Apache Tomcat v9.0.113
Update Tomcat Native to v2.0.13

```shell
git checkout -b 9.0.113
```

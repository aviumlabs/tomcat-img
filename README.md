# Avium Labs Apache Tomcat Docker Image

This is an Apache Tomcat 9 OpenJDK 21 Docker image based on Alpine Linux 
docker image.

This image uses the Apache Tomcat instances architecture in an attempt to 
insulate deployed webapps from Tomcat version upgrades.

There are 5 volumes to plug-in;
- backup  
- instance conf  
- instance logs  
- instance webapps  
- secrets  

The logging properties are modified to identify the log files from a specific 
instance. The instance naming convention does guarantee uniqueness.

The initial configuration settings are in the tomcat.config file.
Modify these settings per your environments requirements.

A self-signed certificate is generated and connectors are defined for the
secure (HTTPS, `TC_SECURE_PORT`) and non-secure (HTTP, `TC_NON_SECURE_PORT`)
ports. Both ports can be set dynamically via environment variables.

The manager webapp is activated and the default passwords are located in the 
/opt/secrets volume.

All secrets in `/opt/secrets` are created with `0o600` permissions (owner read/write
only), including `tomcat.conf`, `keystore.pass`, `manager.pass`, `rpauser.pass`, and
`jmxuser.pass`. This ensures only the container's owner can read them.


### TLS Certificate
A TLS certificiate is generated at build time. The certificate information is 
generated based on the values defined in the tomcat.config file's `keystore` 
section.

### Ports

Two connectors are configured dynamically at runtime:

| Environment variable | Default | Protocol |
|---|---|---|
| `TC_SECURE_PORT` | `8443` | HTTPS |
| `TC_NON_SECURE_PORT` | `8090` | HTTP |

Both ports can be overridden at runtime via environment variables. `TC_NON_SECURE_PORT`
must be an integer between 1 and 65535. The container runs as an unprivileged user,
so the port must be greater than 1024 (ports below 1024 require root).

> **Note:** server.xml is only edited on first start, so changing a port requires
> resetting `configured = false` in `tomcat.conf` and restarting the container.


## Build an Image

### Build Default

**Regular build**
```sh
export TC_VERSION=9.0.123
```

```sh
docker build --pull --no-cache -t aviumlabs/tomcat:$TC_VERSION-alpine .
```

**Build with sbom and provenance** 
```sh
docker build --pull --no-cache -t aviumlabs/tomcat:$TC_VERSION-alpine --provenance=mode=max --sbom=true .
```

The port settings match the defaults in the Dockerfile and are required to be set to use the run 
command below with this image.
```sh
export TC_NON_SECURE_PORT=8090
```

```sh
export TC_SECURE_PORT=8443
```

```sh
export INST_NAME=tc1
```

```sh
docker run -h ap1.aviumlabs.test --name ap1 -p ${TC_NON_SECURE_PORT}:${TC_NON_SECURE_PORT} -p ${TC_SECURE_PORT}:${TC_SECURE_PORT} -v ap1_tc_backup:/opt/backup -v ap1_tc_inst_logs:/opt/tomcat/instances/$INST_NAME/logs -v ap1_tc_inst_conf:/opt/tomcat/instances/$INST_NAME/conf -v ap1_tc_secrets:/opt/secrets -v ap1_tc_inst_webapps:/opt/tomcat/instances/$INST_NAME/webapps -it --rm aviumlabs/tomcat:$TC_VERSION-alpine
```

## Runtime

```sh
docker exec -it -w /opt/tomcat ap1 /bin/ash
```

## Kubernetes Deployment

This image can run both in Docker and in Kubernetes.

### Host name (virtual host) in Kubernetes

The Tomcat `Host` element routes requests based on the `Host` HTTP header. By default the
`Host` name is set to the container's fully-qualified DNS name (`socket.getfqdn()`), which
in Docker is the value passed with `docker run -h`. In Kubernetes, `socket.getfqdn()` returns
the container ID (a random hash), so you must supply the desired `Host` name explicitly.

Set the `HOSTNAME_FQDN` environment variable to the Kubernetes Service FQDN, e.g.:

```yaml
env:
  - name: HOSTNAME_FQDN
    value: "prod.tomcat.svc.cluster.local"
```

Use the **Service** FQDN (not the pod FQDN): the Service name is stable across rollouts,
while the pod name changes on every update. The same `HOSTNAME_FQDN` value is used for the
Tomcat `Host` name, the HTTPS certificate `keyAlias`, and the Tomcat Manager virtual-host
directory, so all three stay consistent.

Verify the value resolves from inside the pod:

```sh
kubectl exec -it ap1 -- /bin/ash
```

```sh
getent hosts prod.tomcat.svc.cluster.local
```

### Example Deployment

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: tomcat
  namespace: prod
spec:
  replicas: 2
  selector:
    matchLabels:
      app: tomcat
  template:
    metadata:
      labels:
        app: tomcat
    spec:
      containers:
        - name: tomcat
          image: aviumlabs/tomcat:9.0.123-alpine
          env:
            - name: INST_NAME
              value: "tc1"
          env:
            - name: INST_NAME
              value: "tc1"
            - name: HOSTNAME_FQDN
              value: "prod.tomcat.svc.cluster.local"
            # Allow cross-host access to the Manager (e.g. the pod CIDR).
            # Required here because HOSTNAME_FQDN resolves to a Service IP, which
            # is not on the loopback-only default allow list.
            - name: REMOTE_ADDR_ALLOW
              value: "10.42.0.0/16"
            - name: TC_NON_SECURE_PORT
              value: "8090"
            - name: TC_SECURE_PORT
              value: "8443"
              value: "8090"
            - name: TC_SECURE_PORT
              value: "8443"
          ports:
            - containerPort: 8090
            - containerPort: 8443
          volumeMounts:
            - name: backup
              mountPath: /opt/backup
            - name: inst-logs
              mountPath: /opt/tomcat/instances/tc1/logs
            - name: inst-conf
              mountPath: /opt/tomcat/instances/tc1/conf
            - name: secrets
              mountPath: /opt/secrets
            - name: inst-webapps
              mountPath: /opt/tomcat/instances/tc1/webapps
      volumes:
        - name: backup
          emptyDir: {}
        - name: inst-logs
          emptyDir: {}
        - name: inst-conf
          emptyDir: {}
        - name: secrets
          emptyDir: {}
        - name: inst-webapps
          emptyDir: {}
```

> **Note:** `HOSTNAME_FQDN` is optional. If it is not set, the container's fully-qualified
> DNS name is used (`socket.getfqdn()`), which in Docker is the value from `docker run -h`
> and in Kubernetes is the container ID. For stable routing in Kubernetes, always set
> `HOSTNAME_FQDN` to the Service FQDN.

### Manager access control (RemoteAddrValve)

The Tomcat Manager text interface is protected by a `RemoteAddrValve` that, by
default, only allows loopback (`127.0.0.0/8`) and `192.168.0.0/16` addresses.
This keeps the Manager reachable only from the same host it runs on, which is
what a single-container `docker run` setup needs.

To allow cross-host access (for example from other pods or services in
Kubernetes), set the `REMOTE_ADDR_ALLOW` environment variable to a
comma-separated list of CIDRs or address patterns. Each value is added to the
allow list (joined with `|`). For example, to allow the default Kubernetes pod
network (`10.42.0.0/16`) and a custom service CIDR:

```yaml
env:
  - name: REMOTE_ADDR_ALLOW
    value: "10.42.0.0/16,172.18.0.0/16"
```

The default pod CIDR can be discovered with:

```sh
kubectl config view --raw -o jsonpath='{.clusters[?(@.cluster.networks[?(@.cidr != null)]).cluster.networks[?(@.cidr != null)]}.cluster.networks[?(@.cidr != null)]}.cidr'
```

> **Note:** `REMOTE_ADDR_ALLOW` is optional. If it is not set, only loopback and
> `192.168.0.0/16` addresses are allowed. Set it to the pod network CIDR(s) when
> the Manager must be reachable from other hosts.

## Tomcat Testing

Test the pre-configured rpa user.
- The configured rpa account is: `rpatomcat`
- The generated password for the account is in the `/opt/secrets/rpauser.pass` file.

```sh
curl -k -u <username:password> https://localhost:${TC_SECURE_PORT}/manager/text/list
```

>  
> OK - Listed applications for virtual host [ap1.aviumlabs.test]  
> /manager:running:0:/usr/local/tomcat/webapps/manager  
>  


## Internal

Push to docker hub:
```sh 
docker push aviumlabs/tomcat:$TC_VERSION-alpine
```


## Issues

### commons-daemon compile

Not currently utilizing jsvc to manage instances.

```
In file included from jsvc-unix.c:17:
jsvc.h:32:5: error: cannot use keyword 'false' as enumeration constant
32 |     false,
|     ^~~~~
jsvc.h:32:5: note: 'false' is a keyword with '-std=c23' onwards
jsvc.h:34:3: error: expected ';', identifier or '(' before 'bool'
34 | } bool;
```

https://www.mail-archive.com/pkg-java-maintainers@alioth-lists.debian.net/msg33392.html

https://github.com/apache/commons-daemon

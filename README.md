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
only), including `tomcat.conf`, `keystore.pass`, `manager.pass`, `rpausepass`, and
`jmxuser.pass`. This ensures only the container's owner can read them.


## TLS Certificate
A TLS certificiate is generated at build time. The certificate information is 
generated based on the values defined in the tomcat.config file's `keystore` 
section.

## Ports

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


## Default Image Build


**Build the image:**
```sh
export TC_VERSION=9.0.123
```

```sh
docker build --pull --no-cache -t aviumlabs/tomcat:$TC_VERSION-alpine .
```

**Build with sbom and provenance:** 
```sh
docker build --pull --no-cache -t aviumlabs/tomcat:$TC_VERSION-alpine --provenance=mode=max --sbom=true .
```

## Default Container Run

** Source the environment variables needed to start the container:**
```sh
set -a
```

```sh
. .env
```

```sh
set +a
```

**Start the container:**
```sh
docker run \
--name ${TC_NAME} \
--env-file .env \
-e TC_HOSTNAME_FQDN=${TC_HOSTNAME_FQDN} \
-p ${TC_NON_SECURE_PORT}:${TC_NON_SECURE_PORT} \
-p ${TC_SECURE_PORT}:${TC_SECURE_PORT} \
-v ${TC_NAME}_tc_secrets:/opt/secrets \
-v ${TC_NAME}_tc_backup:/opt/backup \
-v ${TC_NAME}_tc_inst_logs:/opt/tomcat/instances/${TC_INSTANCE_NAME}/logs \
-v ${TC_NAME}_tc_inst_conf:/opt/tomcat/instances/${TC_INSTANCE_NAME}/conf \
-v ${TC_NAME}_tc_inst_webapps:/opt/tomcat/instances/${TC_INSTANCE_NAME}/webapps \
-it --rm aviumlabs/tomcat:${TC_VERSION}-alpine 
```

## Default Runtime Access

```sh
docker exec -it -w /opt/tomcat $TC_NAME /bin/ash
```

## Build Your Own Image

The image ships with default settings, but you can customize it for your
environment before building. Two files control the image:

- **`tomcat.conf`** — the Tomcat instance configuration: the Manager and Tomcat
  users (`rpauser`, `jmxuser`), their password files, and the keystore section.
- **`.env`** — the container environment: the HTTP/HTTPS ports, the instance
  name, and the virtual host name.

**1. Edit `tomcat.conf`**

Change the values to match your deployment. For example, to use a different
Manager user and password file:

```ini
[tomcat]
home = /opt/tomcat
configured = false
pwlength = 16
runtime_env = Production
manager = manager
rpauser = rpauser
jmxuser = jmxuser
managerpass = manager.pass
rpapass = rpauser.pass
jmxpass = jmxuser.pass


[keystore]
org = Avium Labs
locality = Washington
country = US
keystore = tomcat.jks
keystore_pass = keystore.pass
validity = 180
```

**2. Edit `.env`**

Set the ports, instance name, and virtual host. These values are loaded with
`docker run --env-file .env` and seed the container's environment:

```sh
TC_NAME=ap1
TC_NON_SECURE_PORT=8090
TC_SECURE_PORT=8443
TC_INSTANCE_NAME=tc1
TC_HOSTNAME_FQDN=ap1.aviumlabs.test
```

- `TC_NON_SECURE_PORT` / `TC_SECURE_PORT` must be greater than 1024 (the
  container runs as an unprivileged user).
- `INSTANCE_NAME` must match the instance name used in the volume mount paths.
- `HOSTNAME_FQDN` is used for the Tomcat `Host` element, the HTTPS certificate
  `keyAlias`, and the Manager virtual-host directory.

**3. Build**

```sh
export TC_VERSION=9.0.123
```

```sh
docker build --pull --no-cache -t <your_namespace>/tomcat:${TC_VERSION}-alpine .
```

**4. Run**

Source the environment variables needed to start the container:
```sh
set -a
```

```sh
. .env
```

```sh
set +a
```

Start the container:
```sh
docker run \
--name ${TC_HOSTNAME} \
--env-file .env \
-e TC_HOSTNAME_FQDN=${TC_HOSTNAME_FQDN} \
-p ${TC_NON_SECURE_PORT}:${TC_NON_SECURE_PORT} \
-p ${TC_SECURE_PORT}:${TC_SECURE_PORT} \
-v ${TC_NAME}_tc_secrets:/opt/secrets \
-v ${TC_NAME}_tc_backup:/opt/backup \
-v ${TC_NAME}_tc_inst_logs:/opt/tomcat/instances/${TC_INSTANCE_NAME}/logs \
-v ${TC_NAME}_tc_inst_conf:/opt/tomcat/instances/${TC_INSTANCE_NAME}/conf \
-v ${TC_NAME}_tc_inst_webapps:/opt/tomcat/instances/${TC_INSTANCE_NAME}/webapps \
-it --rm aviumlabs/tomcat:${TC_VERSION}-alpine
```

> **Note:** `server.xml` is only edited on the first start, so changing a port
> requires resetting `configured = false` in `tomcat.conf` and restarting the
> container.

**5. Runtime Access

```sh
docker exec -it -w /opt/tomcat <container_name> /bin/ash
```

## Kubernetes Deployment

This image can run both in Docker and in Kubernetes.

### Host name (virtual host) in Kubernetes

The Tomcat `Host` element routes requests based on the `Host` HTTP header. By default the
`Host` name is set to the container's fully-qualified DNS name (`socket.getfqdn()`), which
in Docker this is the container's hostname. In Kubernetes, `socket.getfqdn()` returns
the container ID (a random hash), so you must supply the desired `Host` name explicitly.

Set the `HOSTNAME_FQDN` environment variable to the Kubernetes Service FQDN, e.g.:

```yaml
env:
  - name: TC_HOSTNAME_FQDN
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
            - name: TC_INSTANCE_NAME
              value: "tc1"
          env:
            - name: TC_INSTANCE_NAME
              value: "tc1"
            - name: TC_HOSTNAME_FQDN
              value: "prod.tomcat.svc.cluster.local"
            # Allow cross-host access to the Manager (e.g. the pod CIDR).
            # Required here because HOSTNAME_FQDN resolves to a Service IP, which
            # is not on the loopback-only default allow list.
            - name: TC_REMOTE_ADDR_ALLOW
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


## Manager access control (RemoteAddrValve)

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
  - name: TC_REMOTE_ADDR_ALLOW
    value: "10.42.0.0/16,172.18.0.0/16"
```

The default pod CIDR can be discovered with:

```sh
kubectl config view --raw -o jsonpath='{.clusters[?(@.cluster.networks[?(@.cidr != null)]).cluster.networks[?(@.cidr != null)]}.cluster.networks[?(@.cidr != null)]}.cidr'
```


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

---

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

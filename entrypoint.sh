#!/usr/bin/env python
# Copyright 2024, 2025, 2026 Michael Konrad 
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#       http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

import configparser
import logging
import os
import random
import re
import string
import socket
import subprocess
import sys


def main():
    tomcat_config, keystore_config = parse_config()

    # print ("Tomcat configuration...\n" + str(tomcat_config))
    # print ("Keystore configuration..." + str(keystore_config))

    if tomcat_config['configured'].lower() != 'true':
        configure_tomcat(tomcat_config, keystore_config)
        tomcat_config['configured'] = 'true'
        save_config(tomcat_config, keystore_config)

    cat_path = os.path.join(os.environ['CATALINA_HOME'], 'bin', 'catalina.sh')

    try:
        subprocess.run([cat_path, 'run'])
    except KeyboardInterrupt:
        print("Exiting Apache Tomcat...")

    sys.exit()


def configure_tomcat(tomcat_config: dict, keystore_config: dict):
    # Generate a random password for the keystore
    keystore_pass_path = os.path.join(os.environ['SECRETS_HOME'], keystore_config['keystore_pass'])
    if not os.path.isfile(keystore_pass_path):
        keystore_pass = gen_random_password()
        write_secret(keystore_pass_path, keystore_pass)

    else:
        with open(keystore_pass_path, 'r') as f:
            keystore_pass = f.read().strip()

    # Create a Java Keystore
    org = keystore_config['org']
    locality = keystore_config['locality']
    country = keystore_config['country']
    validity = keystore_config['validity']
    # Use the requested Host/FQDN if provided (e.g. the Kubernetes Service FQDN),
    # otherwise fall back to the container's fully-qualified DNS name.
    fqdn = os.environ.get('TC_HOSTNAME_FQDN', socket.getfqdn())
    d_name = f"CN={fqdn},L={locality},O={org},C={country}"
    keystore_path = os.path.join(os.environ['CATALINA_BASE'], 'conf', keystore_config['keystore'])
    if not os.path.isfile(keystore_path):
        ks_out = subprocess.Popen(["/usr/bin/keytool",
                                   "-genkeypair",
                                   "-keyalg", "EC",
                                   "-groupname", "secp384r1",
                                   "-alias", fqdn,
                                   "-dname", d_name,
                                   "-validity", validity,
                                   "-keystore", keystore_path,
                                   "-storepass", keystore_pass], 
                                  stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT)

        stdout, stderr = ks_out.communicate()

        if stderr:
            print("Error creating Java Keystore...")
            print(stderr.decode())
            sys.exit(1)
        else:
            print("Java Keystore created.")

    else:
        print("Keystore already exists, skipping creation.")

    # Configure server.xml for SSL and UTF-8 encoding
    configure_server_xml(keystore_path, keystore_pass, fqdn)

    # Configure logging.properties
    configure_logging_properties()

    # Configure Tomcat Manager
    configure_tomcat_manager(org, tomcat_config['runtime_env'], fqdn)

    # Configure Tomcat users
    configure_tomcat_manager_users(tomcat_config)


def configure_server_xml(keystore_path: str, keystore_pass: str, fqdn: str):
    server_xml_path = os.path.join(os.environ['CATALINA_BASE'], 'conf', 'server.xml')

    with open(server_xml_path, 'r') as f:
        server_xml = f.read()

    # Modify the server.xml content based on the configuration
    # Add SSL Connector
    tls_port = os.environ['TC_SECURE_PORT']
    match_line = r'<Service name="Catalina">'
    connector = (
        f"\n\n    <Connector port=\"{tls_port}\" maxThreads=\"200\" scheme=\"https\""
        f"\n\t       secure=\"true\" SSLEnabled=\"true\" keystoreFile=\"{keystore_path}\""
        f"\n\t       keystorePass=\"{keystore_pass}\" keyAlias=\"{fqdn}\""
        f"\n\t       sslEnabledProtocols=\"TLSv1.3\" clientAuth=\"false\""
        f"\n\t       sslProtocol=\"TLS\""
        f"\n\t       URIEncoding=\"UTF-8\""
        f"\n\t       />"
    )

    server_xml = re.sub(match_line, match_line + connector, server_xml)

    # Read and validate the non-secure (HTTP) port
    try:
        non_secure_port = int(os.environ['TC_NON_SECURE_PORT'])
        if not (1 <= non_secure_port <= 65535):
            raise ValueError
    except (KeyError, ValueError):
        print(f"Error: TC_NON_SECURE_PORT must be an integer between 1 and 65535.")
        sys.exit(1)

    # Replace the HTTP connector's port with the configured non-secure port
    # and add UTF-8 URIEncoding. The connector is matched by its protocol
    # (not its port) so the replacement works regardless of the starting port.
    match_term = r'<Connector[^>]*protocol="HTTP/1.1"(.*?)maxParameterCount="1000"'
    append_term = "\n\t       URIEncoding=\"UTF-8\""

    server_xml = re.sub(
        match_term,
        lambda m: m.group(0).replace('port="8080"', f'port="{non_secure_port}"') + append_term,
        server_xml,
        flags = re.DOTALL,
    )

    # Update defaultHost in Engine
    match_term = r'<Engine name="Catalina" defaultHost="localhost">'
    replace_term = f'<Engine name="Catalina" defaultHost="{fqdn}" jvmRoute="{os.environ["TC_INSTANCE_NAME"]}">'

    # Preview the match
    #match = re.search(match_term, server_xml)
    #print(match.group(0))

    # Apply the change
    server_xml = re.sub(match_term, replace_term, server_xml)

    # Update Host to hostname
    match_term = r'<Host name="localhost"  appBase="webapps"'
    replace_term = f'<Host name="{fqdn}"  appBase="webapps"'

    # Preview the match
    #match = re.search(match_term, server_xml)
    #print(match.group(0))

    # Apply the change
    server_xml = re.sub(match_term, replace_term, server_xml)

    # Update AccessLog prefix to instance name
    match_term = r'prefix="localhost_access_log" suffix=".txt"'
    replace_term = f'prefix="{os.environ["TC_INSTANCE_NAME"]}-access-log" suffix=".txt"'

    # Preview the match
    #match = re.search(match_term, server_xml)
    #print(match.group(0))

    # Apply the change
    server_xml = re.sub(match_term, replace_term, server_xml)

    with open(server_xml_path, 'w') as f:
        f.write(server_xml)

    print("Server.xml configured.")


def configure_logging_properties():
    logging_properties_path = os.path.join(os.environ['CATALINA_BASE'], 'conf', 'logging.properties')
    instance_name = os.environ['TC_INSTANCE_NAME']

    with open(logging_properties_path, 'r') as f:
        logging_properties = f.read()

    # Modify logging properties as needed
    # Update localhost to server name

    # Preview the match
    match_term = r'localhost'
    #match = re.findall(match_term, logging_properties)
    #print(match.group(0))

    # Apply the change
    logging_properties = re.sub(match_term, instance_name, logging_properties)

    # Update Catalina log file name
    match_term = r'(prefix = )(catalina\.)'
    replace_term = f'\\1{instance_name}-\\2'
    # Preview the match
    #match = re.findall(match_term, logging_properties)
    #print(match.group(0))

    # Apply the change
    logging_properties = re.sub(match_term, replace_term, logging_properties)

    # Update Manager log file name
    match_term = r'(prefix = )(manager\.)'
    replace_term = f'\\1{instance_name}-\\2'

    # Preview the match
    #match = re.findall(match_term, logging_properties)
    #print(match.group(0))

    # Apply the change
    logging_properties = re.sub(match_term, replace_term, logging_properties)

    # Update HostManager log file name
    match_term = r'(prefix = )(host-manager\.)'
    replace_term = f'\\1{instance_name}-\\2'

    # Preview the match
    #match = re.findall(match_term, logging_properties)
    #print(match.group(0))

    # Apply the change
    logging_properties = re.sub(match_term, replace_term, logging_properties)

    with open(logging_properties_path, 'w') as f:
        f.write(logging_properties)

    print("Logging.properties configured.")


def configure_tomcat_manager(org: str, runtime_env: str, fqdn: str):
    # Set up Tomcat Manager application
    mgr_xml_dir = os.path.join(os.environ['CATALINA_BASE'], 'conf', 'Catalina', fqdn)
    mgr_xml_path = os.path.join(os.environ['CATALINA_BASE'], 'conf', 'Catalina', fqdn, 'manager.xml')

    # Build the RemoteAddrValve allow list (see build_remote_addr_allow()).
    mgr_xml_content = build_manager_xml(build_remote_addr_allow())

    if not os.path.isdir(mgr_xml_dir):
        os.makedirs(mgr_xml_dir)

    with open(mgr_xml_path, 'w') as f:
        f.write(mgr_xml_content)

    # Brand Tomcat Manager 
    manager_web_xml_path = os.path.join(os.environ['CATALINA_HOME'], 'webapps', 'manager', 'WEB-INF', 'web.xml')

    with open(manager_web_xml_path, 'r') as f:
        manager_web_xml = f.read()

    # Modify Sub-Title
    match_term = r'(<param-value>)Sub-Title(</param-value>)'
    replace_term = r'\1' + f'<br><i style="color:GoldenRod">{org} {runtime_env} - Apache Tomcat Manager</i></br>' + r'\2'

    # Preview the match
    #match = re.search(match_term, manager_web_xml)
    #print(match.group(0))

    # Apply the change
    manager_web_xml = re.sub(match_term, replace_term, manager_web_xml)

    # Uncomment Sub-Tile parameter
    # <!-- Uncomment this to set a sub-title for the manager web application main
    #     page. It must be XML escaped, valid HTML.
    #<init-param>
    #  <param-name>htmlSubTitle</param-name>
    #  <param-value><br><i style="color:GoldenRod">Avium Labs Development Manager</i></param-value>
    #</init-param>
    #-->
    match_term = r'(<!-- Uncomment this to set a sub-title.*)(<init-param>.*?htmlSubTitle.*?</init-param>).*?-->'
    replace_term = r'\1-->\n    \2'

    # Preview the match
    match = re.search(match_term, manager_web_xml, re.DOTALL)
    #print(match.group(0))

    # Apply the change
    manager_web_xml = re.sub(match_term, replace_term, manager_web_xml, flags=re.DOTALL)

    # Update web.xml file
    with open(manager_web_xml_path, 'w') as f:
        f.write(manager_web_xml)

    print("Tomcat Manager configured.")


def configure_tomcat_manager_users(tomcat_config: dict):
    tomcat_users_xml_path = os.path.join(os.environ['CATALINA_BASE'], 'conf', 'tomcat-users.xml')
    mgr_pass_path = os.path.join(os.environ['SECRETS_HOME'], tomcat_config['managerpass'])
    rpa_pass_path = os.path.join(os.environ['SECRETS_HOME'], tomcat_config['rpapass'])
    jmx_pass_path = os.path.join(os.environ['SECRETS_HOME'], tomcat_config['jmxpass'])

    # Future use, _PASS_FILEs are not currently populated by default.
    mgr_pass_file = os.environ['MGR_PASS_FILE']
    rpauser_pass_file = os.environ['RPAUSER_PASS_FILE']
    jmxuser_pass_file = os.environ['JMXUSER_PASS_FILE']

    if mgr_pass_file:
        mgr_pass_path = mgr_pass_file

    if rpauser_pass_file:
        rpa_pass_path = rpauser_pass_file

    if jmxuser_pass_file:
        jmx_pass_path = jmxuser_pass_file

    # Set default passwords
    manager = tomcat_config['manager']
    rpauser = tomcat_config['rpauser']
    jmxuser = tomcat_config['jmxuser']

    if os.path.isfile(mgr_pass_path):
        with open(mgr_pass_path, 'r') as f:
            managerpass = f.read().strip()
    else:
        managerpass = gen_random_password()
        with open(mgr_pass_path, 'w') as f:
            f.write(managerpass)
        os.chmod(mgr_pass_path, 0o600)

    if os.path.isfile(rpa_pass_path):
        with open(rpa_pass_path, 'r') as f:
            rpapass = f.read().strip()
    else:
        rpapass = gen_random_password()
        with open(rpa_pass_path, 'w') as f:
            f.write(rpapass)
        os.chmod(rpa_pass_path, 0o600)

    if os.path.isfile(jmx_pass_path):
        with open(jmx_pass_path, 'r') as f:
            jmxpass = f.read().strip()
    else:
        jmxpass = gen_random_password()
        with open(jmx_pass_path, 'w') as f:
            f.write(jmxpass)
        os.chmod(jmx_pass_path, 0o600)

    with open(tomcat_users_xml_path, 'r') as f:
        tomcat_users_xml = f.read()

    match_admin = r'.*(<user username=")admin(" password=").*?(" roles="manager-gui"/>)'
    replace_admin = lambda m: f'  {m.group(1)}{manager}{m.group(2)}{managerpass}{m.group(3)}'

    # Preview the match
    #match = re.search(match_admin, tomcat_users_xml)

    # Apply the change
    tomcat_users_xml = re.sub(match_admin, replace_admin, tomcat_users_xml)

    # Add JMX user
    match_robot = r'.*(<user username=")robot(" password=").*?(" roles="manager-script"/>)'
    #print("Match robot: ", match_robot)
    replace_robot = lambda m: f'  {m.group(1)}{rpauser}{m.group(2)}{rpapass}{m.group(3)}'
    #print("Replace robot: ", replace_robot)

    # Preview the match
    #match = re.search(match_robot, tomcat_users_xml)
    #print(match.group(0))

    # Apply the change
    append_jmx = f'\n  <user username="{jmxuser}" password="{jmxpass}" roles="manager-jmx"/>'

    tomcat_users_xml = re.sub(
        match_robot,
        lambda m: f'  {m.group(1)}{rpauser}{m.group(2)}{rpapass}{m.group(3)}{append_jmx}',
        tomcat_users_xml
    )

    # Uncomment users
    match_term = r'(<!--?[\s]*<user username="manager".*?roles="manager-jmx"/>.*?-->)'
    replace_term = lambda m: m.group(0).replace('<!--', '').replace('-->', '')

    # Preview the match
    #match = re.search(match_term, tomcat_users_xml, re.DOTALL)
    #print(match.group(0))

    # Apply the change
    tomcat_users_xml = re.sub(match_term, replace_term, tomcat_users_xml, flags=re.DOTALL)

    # Update tomcat-users.xml
    with open(tomcat_users_xml_path, 'w') as f:
        f.write(tomcat_users_xml)

    print("Tomcat users configured.")


def gen_random_password(length: int = 16) -> str:
    characters = string.ascii_letters + string.digits
    password = ''.join(random.choice(characters) for i in range(length))

    return password


# Default RemoteAddrValve allow list (comma-separated CIDRs, matching the
# original Tomcat Manager valve). The Manager is reachable from the same
# host and on the IPv6 loopback.
DEFAULT_ALLOW = "127.0.0.0/8,::1/128"

MANAGER_XML_TEMPLATE = r"""<?xml version="1.0" encoding="UTF-8"?>
<!--
  Licensed to the Apache Software Foundation (ASF) under one or more
  contributor license agreements.  See the NOTICE file distributed with
  this work for additional information regarding copyright ownership.
  The ASF licenses this file to You under the Apache License, Version 2.0
  (the "License"); you may not use this file except in compliance with
  the License.  You may obtain a copy of the License at

      http://www.apache.org/licenses/LICENSE-2.0

  Unless required by applicable law or agreed to in writing, software
  distributed under the License is distributed on an "AS IS" BASIS,
  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
  See the License for the specific language governing permissions and
  limitations under the License.
-->
<!--

    Context configuration file for the Tomcat Manager Web App

-->
<Context docBase="${catalina.home}/webapps/manager"
         privileged="true" antiResourceLocking="false" >
  <CookieProcessor className="org.apache.tomcat.util.http.Rfc6265CookieProcessor"
                   sameSiteCookies="strict" />
  <Valve className="org.apache.catalina.valves.RemoteCIDRValve"
         allow="REMOTE_ADDR_ALLOW_PLACEHOLDER" />
  <Manager sessionAttributeValueClassNameFilter="java\.lang\.(?:Boolean|Integer|Long|Number|String)|org\.apache\.catalina\.filters\.CsrfPreventionFilter\$LruCache(?:\$1)?|java\.util\.(?:Linked)?HashMap"/>
</Context>
    """


def build_remote_addr_allow() -> str:
    """Return the RemoteCIDRValve allow list.

    The default list is the comma-separated CIDRs in DEFAULT_ALLOW. Any
    addresses provided in the TC_REMOTE_ADDR_ALLOW environment variable are
    appended to that default list. The value is a comma-separated list of
    CIDRs or address patterns (RemoteCIDRValve format); surrounding quotes and
    whitespace are stripped from each entry.
    """
    allow = list(DEFAULT_ALLOW.split(','))
    user = os.environ.get('TC_REMOTE_ADDR_ALLOW')
    if user:
        for item in user.split(','):
            cleaned = item.strip().strip('"').strip("'")
            if cleaned:
                allow.append(cleaned)
    return ",".join(allow)


def build_manager_xml(allow_list: str) -> str:
    """Returns the manager.xml Context content with the allow list substituted."""
    return MANAGER_XML_TEMPLATE.replace("REMOTE_ADDR_ALLOW_PLACEHOLDER", allow_list)


def write_secret(path: str, content: str) -> None:
    """Write a secret file with restrictive 0o600 permissions."""
    with open(path, 'w') as f:
        f.write(content)
    os.chmod(path, 0o600)


def parse_config():
    print("Parsing configuration...")
    # print("Environment variables...\n" + str(os.environ))
    if 'WORKDIR' not in os.environ:
        # print("WORKDIR environment variable is not set.")
        os.environ['WORKDIR'] = os.path.join(os.sep, r'opt', r'tomcat')

    if 'SECRETS_HOME' not in os.environ:
        # print("SECRETS_HOME environment variable is not set.")
        os.environ['SECRETS_HOME'] = os.path.join(os.sep, r'opt', r'secrets')

    # Use this configuration file after initial pre-configuration in WORKDIR
    conf_file = os.path.join(os.environ['SECRETS_HOME'], 'tomcat.conf')

    if not os.path.isfile(conf_file):
        # initial pre-configuration read-only version in WORKDIR
        conf_file = os.path.join(os.environ['WORKDIR'], '.tomcat.conf')

    if not os.path.isfile(conf_file):
        print(f"Configuration file {conf_file} not found.")
        sys.exit(1)
    else:
        # print(f"Reading configuration from {conf_file}.")
        parser = configparser.ConfigParser()
        parser.read(conf_file)

        tomcat_config = {}

        if 'tomcat' in parser:
            tomcat_config = dict(parser['tomcat'])

        keystore_config = {}

        if 'keystore' in parser:
            keystore_config = dict(parser['keystore'])

        print("Configuration parsed successfully.")
        return tomcat_config, keystore_config


def save_config(tomcat_config: dict, keystore_config: dict):
    conf_file = os.path.join(os.environ['SECRETS_HOME'], 'tomcat.conf')

    parser = configparser.ConfigParser()
    parser['tomcat'] = tomcat_config
    parser['keystore'] = keystore_config

    with open(conf_file, 'w') as configfile:
        parser.write(configfile)
    os.chmod(conf_file, 0o600)


if __name__ == "__main__":
    main()

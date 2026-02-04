#!/bin/bash

# ---------------------------------------------------------
# Nice Bro
# Wazuh Stack Auto Installer (SIEM ONLY / NO BLOCKING)
# Author: Alikhan Karabaev
# ---------------------------------------------------------

set -e

IP=$(hostname -I | awk '{print $1}')
HN=$(hostname)
SCRIPT_DIR=$(dirname "$(readlink -f "$0")")

echo "[+] Hostname: $HN"
echo "[+] IP: $IP"

apt-get update
apt-get install -y curl gnupg apt-transport-https debconf adduser procps tar libcap2-bin debhelper

# Repo
curl -s https://packages.wazuh.com/key/GPG-KEY-WAZUH | \
gpg --no-default-keyring --keyring gnupg-ring:/usr/share/keyrings/wazuh.gpg --import
chmod 644 /usr/share/keyrings/wazuh.gpg
echo "deb [signed-by=/usr/share/keyrings/wazuh.gpg] https://packages.wazuh.com/4.x/apt/ stable main" \
> /etc/apt/sources.list.d/wazuh.list
apt-get update

# Certs
curl -sO https://packages.wazuh.com/4.12/wazuh-certs-tool.sh

cat <<EOF > "$SCRIPT_DIR/config.yml"
nodes:
  indexer:
    - name: $HN
      ip: $IP
  server:
    - name: $HN
      ip: $IP
  dashboard:
    - name: $HN
      ip: $IP
EOF

bash wazuh-certs-tool.sh -A

TAR_NAME=wazuh-certificates.tar
tar -cf "$SCRIPT_DIR/$TAR_NAME" -C wazuh-certificates .
rm -rf wazuh-certificates

# ================= INDEXER =================
apt-get install -y wazuh-indexer
mkdir -p /etc/wazuh-indexer/certs
tar -xf "$SCRIPT_DIR/$TAR_NAME" -C /etc/wazuh-indexer/certs

cd /etc/wazuh-indexer/certs
mv "$HN.pem" indexer.pem
mv "$HN-key.pem" indexer-key.pem
chmod 500 .
chmod 400 *
chown -R wazuh-indexer:wazuh-indexer .

cat <<EOF > /etc/wazuh-indexer/opensearch.yml
network.host: $IP
node.name: $HN
cluster.initial_master_nodes: [$HN]
cluster.name: wazuh-cluster
path.data: /var/lib/wazuh-indexer
path.logs: /var/log/wazuh-indexer
plugins.security.ssl.http.enabled: true
plugins.security.ssl.http.pemcert_filepath: certs/indexer.pem
plugins.security.ssl.http.pemkey_filepath: certs/indexer-key.pem
plugins.security.ssl.http.pemtrustedcas_filepath: certs/root-ca.pem
plugins.security.ssl.transport.pemcert_filepath: certs/indexer.pem
plugins.security.ssl.transport.pemkey_filepath: certs/indexer-key.pem
plugins.security.ssl.transport.pemtrustedcas_filepath: certs/root-ca.pem
plugins.security.ssl.transport.enforce_hostname_verification: false
compatibility.override_main_response_version: true
EOF

systemctl enable --now wazuh-indexer
/usr/share/wazuh-indexer/bin/indexer-security-init.sh

# ================= MANAGER =================
apt-get install -y wazuh-manager

cat <<EOF > /var/ossec/etc/ossec.conf
<ossec_config>

  <!-- 🚫 HARD DISABLE ACTIVE RESPONSE -->
  <active-response>
    <disabled>yes</disabled>
  </active-response>

  <global>
    <jsonout_output>yes</jsonout_output>
    <alerts_log>yes</alerts_log>
    <logall>yes</logall>
    <logall_json>yes</logall_json>
  </global>

  <alerts>
    <log_alert_level>3</log_alert_level>
  </alerts>

  <remote>
    <connection>secure</connection>
    <port>1514</port>
    <protocol>tcp</protocol>
  </remote>

  <rootcheck>
    <disabled>no</disabled>
    <frequency>12h</frequency>
  </rootcheck>

  <sca>
    <enabled>yes</enabled>
    <interval>12h</interval>
  </sca>

  <vulnerability-detection>
    <enabled>yes</enabled>
    <feed-update-interval>60m</feed-update-interval>
  </vulnerability-detection>

  <syscheck>
    <disabled>no</disabled>
    <frequency>12h</frequency>
    <scan_on_start>yes</scan_on_start>
  </syscheck>

  <!-- ❌ NO disable-account / NO iptables / NO firewall -->

  <localfile>
    <log_format>syslog</log_format>
    <location>/var/log/auth.log</location>
  </localfile>

  <ruleset>
    <rule_dir>ruleset/rules</rule_dir>
    <decoder_dir>ruleset/decoders</decoder_dir>
  </ruleset>

</ossec_config>
EOF

systemctl enable --now wazuh-manager

# ================= FILEBEAT =================
apt-get install -y filebeat
mkdir -p /etc/filebeat/certs
tar -xf "$SCRIPT_DIR/$TAR_NAME" -C /etc/filebeat/certs

cd /etc/filebeat/certs
mv "$HN.pem" filebeat.pem
mv "$HN-key.pem" filebeat-key.pem
chmod 400 *
chown -R root:root .

cat <<EOF > /etc/filebeat/filebeat.yml
output.elasticsearch:
  hosts: ["https://$IP:9200"]
  username: admin
  password: admin
  ssl.certificate_authorities: ["/etc/filebeat/certs/root-ca.pem"]
  ssl.certificate: "/etc/filebeat/certs/filebeat.pem"
  ssl.key: "/etc/filebeat/certs/filebeat-key.pem"

filebeat.modules:
  - module: wazuh
    alerts:
      enabled: true
EOF

systemctl enable --now filebeat

# ================= DASHBOARD =================
apt-get install -y wazuh-dashboard
mkdir -p /etc/wazuh-dashboard/certs
tar -xf "$SCRIPT_DIR/$TAR_NAME" -C /etc/wazuh-dashboard/certs

cd /etc/wazuh-dashboard/certs
mv "$HN.pem" dashboard.pem
mv "$HN-key.pem" dashboard-key.pem
chmod 400 *
chown -R wazuh-dashboard:wazuh-dashboard .

cat <<EOF > /etc/wazuh-dashboard/opensearch_dashboards.yml
server.host: 0.0.0.0
server.port: 443
opensearch.hosts: ["https://$IP:9200"]
server.ssl.enabled: true
server.ssl.certificate: certs/dashboard.pem
server.ssl.key: certs/dashboard-key.pem
opensearch.ssl.certificateAuthorities: ["certs/root-ca.pem"]
EOF

systemctl enable --now wazuh-dashboard

echo "[✓] SIEM MODE ENABLED — NO BLOCKING"
echo "Open: https://$IP"

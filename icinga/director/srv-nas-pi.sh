#!/bin/bash
# Director objects for monitoring srv-nas-pi (OMV) through the Icinga agent.
# Run on srv-monitor: sudo bash srv-nas-pi.sh
# Re-runnable: objects and templates are updated in place. Apply rules that already
# exist are skipped (the Director CLI cannot look them up by name); change those in
# the web UI under Director > Services > Service Apply Rules.
# Plugins and sudoers on the NAS: https://github.com/theking2/srv-nas-pi/tree/main/icinga
set -euo pipefail
export TERM=dumb
P=/usr/local/lib/nagios/plugins
HOST=srv-nas-pi.kingma

# obj <type> <name> <json> [host]: create, or update if it exists
obj() {
  local t=$1 n=$2 j=$3 h=${4:-}
  local hostarg=()
  [ -n "$h" ] && hostarg=(--host "$h")
  if [[ $j == *'"object_type":"apply"'* ]]; then
    if [ "$(mysql -N director -e "SELECT COUNT(*) FROM icinga_service WHERE object_type='apply' AND object_name='$n'")" != 0 ]; then
      echo "Apply rule '$n' exists, skipped"; return
    fi
    icingacli director "$t" create "$n" --json "$j"; return
  fi
  if icingacli director "$t" exists "$n" "${hostarg[@]}" >/dev/null 2>&1; then
    icingacli director "$t" set "$n" "${hostarg[@]}" --json "$j" --replace
  else
    icingacli director "$t" create "$n" --json "$j"
  fi
}

### Check commands (deployed to director-global, so the agent gets them)
obj command zpool '{"object_type":"object","methods_execute":"PluginCheck","command":"'$P'/check_zpool",
  "arguments":{"-p":{"value":"$zpool_name$"},"-w":{"value":"$zpool_warn$"},"-c":{"value":"$zpool_crit$"}}}'
obj command smart_disk '{"object_type":"object","methods_execute":"PluginCheck","command":"'$P'/check_smart_disk",
  "arguments":{"-D":{"value":"$smart_device$","required":true},"-d":{"value":"$smart_type$"},"-w":{"value":"$smart_temp_warn$"},"-c":{"value":"$smart_temp_crit$"}}}'
obj command pi_health '{"object_type":"object","methods_execute":"PluginCheck","command":"'$P'/check_pi_health",
  "arguments":{"-w":{"value":"$pi_temp_warn$"},"-c":{"value":"$pi_temp_crit$"}}}'
obj command memavail '{"object_type":"object","methods_execute":"PluginCheck","command":"'$P'/check_memavail",
  "arguments":{"-w":{"value":"$memavail_warn$"},"-c":{"value":"$memavail_crit$"}}}'
obj command units '{"object_type":"object","methods_execute":"PluginCheck","command":"'$P'/check_units",
  "arguments":{"units":{"value":"$units_list$","skip_key":true,"required":true}}}'
obj command link '{"object_type":"object","methods_execute":"PluginCheck","command":"'$P'/check_link",
  "arguments":{"-i":{"value":"$link_iface$","required":true},"-s":{"value":"$link_speed$"},"-a":{"value":"$link_address$"},
  "-g":{"value":"$link_gateway$"},"-w":{"value":"$link_warn$"},"-c":{"value":"$link_crit$"}}}'

obj command docker_containers '{"object_type":"object","methods_execute":"PluginCheck","command":"'$P'/check_docker",
  "arguments":{"containers":{"value":"$docker_containers$","skip_key":true,"required":true}}}'

### Templates (named base-* because conf.d already defines generic-service)
obj host linux-agent '{"object_type":"template","check_command":"hostalive",
  "has_agent":"y","master_should_connect":"y","accept_config":"y",
  "max_check_attempts":"3","check_interval":"60","retry_interval":"30"}'
obj service base-service '{"object_type":"template","max_check_attempts":"3","check_interval":"300","retry_interval":"60"}'
obj service base-agent-service '{"object_type":"template","imports":["base-service"],"use_agent":"y"}'

### Base services for every host that imports linux-agent
LINUX='"linux-agent"=host.templates'
obj service disk '{"object_type":"apply","imports":["base-agent-service"],"check_command":"disk","assign_filter":"'"${LINUX//\"/\\\"}"'",
  "vars":{"disk_wfree":"15%","disk_cfree":"5%",
  "disk_exclude_type":["none","tmpfs","sysfs","proc","configfs","devtmpfs","devfs","mtmfs","tracefs","cgroup","cgroup2",
   "fuse.*","fdescfs","overlay","nsfs","squashfs","zfs","cifs","smb3","nfs","nfs4","autofs","ramfs","efivarfs"]}}'
obj service load '{"object_type":"apply","imports":["base-agent-service"],"check_command":"load","assign_filter":"'"${LINUX//\"/\\\"}"'"}'
obj service memory '{"object_type":"apply","imports":["base-agent-service"],"check_command":"memavail","assign_filter":"'"${LINUX//\"/\\\"}"'"}'
obj service swap '{"object_type":"apply","imports":["base-agent-service"],"check_command":"swap","assign_filter":"'"${LINUX//\"/\\\"}"'",
  "vars":{"swap_wfree":"40%","swap_cfree":"20%"}}'
obj service procs '{"object_type":"apply","imports":["base-agent-service"],"check_command":"procs","assign_filter":"'"${LINUX//\"/\\\"}"'",
  "vars":{"procs_warning":"700","procs_critical":"1000"}}'
obj service apt '{"object_type":"apply","imports":["base-agent-service"],"check_command":"apt","assign_filter":"'"${LINUX//\"/\\\"}"'",
  "check_interval":"3600","retry_interval":"600"}'
obj service ping '{"object_type":"apply","imports":["base-service"],"check_command":"ping4","assign_filter":"'"${LINUX//\"/\\\"}"'",
  "check_interval":"60","retry_interval":"30"}'
obj service ssh '{"object_type":"apply","imports":["base-service"],"check_command":"ssh","assign_filter":"'"${LINUX//\"/\\\"}"'"}'

### The NAS
obj host "$HOST" '{"object_type":"object","imports":["linux-agent"],"display_name":"srv-nas-pi (OMV)","address":"192.168.111.11",
  "vars":{"os":"Linux","role":"nas"}}'

svc() { obj service "$1" "$2" "$HOST"; }
J() { python3 -c 'import json,sys; d=json.loads(sys.argv[1]); d.update({"object_type":"object","host":sys.argv[2]}); print(json.dumps(d))' "$1" "$HOST"; }

svc "zpool pool0" "$(J '{"imports":["base-agent-service"],"check_command":"zpool","vars":{"zpool_name":"pool0"}}')"
for id in ata-WD_Red_SA500_2.5_4TB_2446BMD00017 ata-WD_Red_SA500_2.5_4TB_2446BMD00094 \
          ata-WD_Red_SA500_2.5_4TB_2446BMD00135 ata-WD_Red_SA500_2.5_4TB_2446BMD00538; do
  svc "smart ${id##*_}" "$(J '{"imports":["base-agent-service"],"check_command":"smart_disk","check_interval":"1800",
    "vars":{"smart_type":"sat","smart_device":"/dev/disk/by-id/'$id'"}}')"
done
# Seagate 1.5 TB backup HDD on USB/eSATA; vendor temperature limit is 55C
svc "smart backup-hdd" "$(J '{"imports":["base-agent-service"],"check_command":"smart_disk","check_interval":"1800",
  "vars":{"smart_type":"usbsunplus","smart_device":"/dev/disk/by-id/usb-ST315003_41AS_00038d5d-0:0","smart_temp_warn":"50","smart_temp_crit":"55"}}')"
svc "pi health" "$(J '{"imports":["base-agent-service"],"check_command":"pi_health","check_interval":"120"}')"
svc "systemd units" "$(J '{"imports":["base-agent-service"],"check_command":"units",
  "vars":{"units_list":["openmediavault-engined","docker","smartmontools","zfs-zed","nginx","php8.4-fpm","ssh","nut-monitor","collectd","monit"]}}')"

# Docker containers (check_docker: running, not unhealthy, not just restarted)
ctr() { svc "docker $1" "$(J '{"imports":["base-agent-service"],"check_command":"docker_containers","check_interval":"120","retry_interval":"60",
  "vars":{"docker_containers":'"$2"'}}')"; }
ctr Nextcloud    '["nextcloud","nextcloud-db","nextcloud-redis"]'
ctr Lyrion       '["lms"]'
ctr NPM          '["nginx-proxy"]'
ctr Tor          '["tor-relay"]'
ctr Transmission '["transmission"]'

# Web services, checked from srv-monitor against the LAN address (not the WAN hairpin)
web() { svc "$1" "$(J '{"imports":["base-service"],"check_command":"http","vars":'"$2"'}')"; }
web "web OMV"          '{"http_vhost":"srv-nas-pi.kingma","http_port":"8443","http_ssl":true}'
web "web NPM admin"    '{"http_vhost":"npm.kingma","http_ssl":true,"http_sni":true}'
web "web Nextcloud"    '{"http_vhost":"office.kingma.ch","http_ssl":true,"http_sni":true,"http_uri":"/status.php","http_string":"\"maintenance\":false"}'
web "web OnlyOffice"   '{"http_vhost":"cloud.kingma.ch","http_ssl":true,"http_sni":true,"http_uri":"/healthcheck","http_string":"true"}'
web "web Lyrion"       '{"http_port":"9000"}'
web "web HomeAssistant" '{"http_port":"8123"}'
web "web Speedtest"    '{"http_vhost":"speed.kingma.ch","http_ssl":true,"http_sni":true}'
# cert <name> [warn,crit days]: certificate NPM serves for <name> on 192.168.111.11
cert() { svc "cert $1" "$(J '{"imports":["base-service"],"check_command":"http","check_interval":"21600",
  "vars":{"http_vhost":"'$1'","http_ssl":true,"http_sni":true,"http_certificate":"'${2:-21,7}'"}}')"; }
# Let's Encrypt (90 days, NPM renews 30 days before expiry)
for n in office.kingma.ch office.king.ma cloud.kingma.ch speed.kingma.ch home-assistant.kingma.ch; do cert $n; done
# step-ca, renewed on the NAS by npm-cert-renew@<id>.service (step ca renew --daemon) at about 2/3 of the
# lifetime: 30-day certificates at ~10 days left, so 7,3 only fires when renewal has failed for days
for n in lyrion.kingma npm.kingma router.kingma ha.kingma monitor.kingma; do cert $n 7,3; done

# Network links: eth0 = LAN (192.168.111.0/26, home ISP), eth1 = DMZ (192.168.0.0/24, office ISP,
# Renkforce USB adapter; the router forwards WAN 80/443 to 192.168.0.11:9080/9443)
link() { svc "link $1" "$(J '{"imports":["base-agent-service"],"check_command":"link","check_interval":"60","retry_interval":"30",
  "vars":{"link_iface":"'$2'","link_speed":"1000","link_address":"'$3'"}}')"; }
link "eth0 LAN" eth0 192.168.111.11
link "eth1 DMZ" eth1 192.168.0.11
# from srv-monitor: its eth1 is in the same DMZ subnet, so this tests the DMZ link without the router
svc "ping DMZ" "$(J '{"imports":["base-service"],"check_command":"ping4","check_interval":"60","retry_interval":"30",
  "vars":{"ping_address":"192.168.0.11"}}')"
web "web NPM DMZ"      '{"http_address":"192.168.0.11","http_port":"9443","http_vhost":"speed.kingma.ch","http_ssl":true,"http_sni":true}'
# end to end: srv-monitor routes out through the home ISP, so this request comes in from the internet
# through the office router's port forward, the DMZ link and NPM
web "wan office HTTPS" '{"http_address":"speed.kingma.ch","http_vhost":"speed.kingma.ch","http_ssl":true,"http_sni":true}'

icingacli director config deploy

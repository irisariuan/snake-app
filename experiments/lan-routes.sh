#!/bin/sh
# Experiment (not part of the app): do static routes survive when the
# interface address they hang on goes away (as on a Wi-Fi drop)?
set -u
IF=$(netstat -nr -f inet | awk '$1=="default" && $2 !~ /link/ {print $4; exit}')
sw_vers
ifconfig "$IF" alias 10.99.0.2 255.255.255.0
route -n add -inet -net 10.99.5.0/24 10.99.0.1 -ifscope "$IF"
route -n add -inet -host 10.99.6.6 10.99.0.1
route -n add -inet -net 10.99.0.9/32 -interface "$IF" -ifscope "$IF" -cloning
echo "=== with the address"; netstat -nr -f inet | grep "^10\.99"
ifconfig "$IF" -alias 10.99.0.2
echo "=== address removed"; netstat -nr -f inet | grep "^10\.99" || echo "(none left)"
ifconfig "$IF" alias 10.99.0.2 255.255.255.0
echo "=== address back"; netstat -nr -f inet | grep "^10\.99" || echo "(none left)"
ifconfig "$IF" -alias 10.99.0.2
for r in "-net 10.99.5.0/24 -ifscope $IF" "-host 10.99.6.6" "-net 10.99.0.9/32 -ifscope $IF"; do route -n delete -inet $r >/dev/null 2>&1; done

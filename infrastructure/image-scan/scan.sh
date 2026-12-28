# Alerts on running images with a vulnerability on CISA's list of known exploited ones.
set -eu
cd /tmp
known() { /grype -o template -t /scan/known-exploited.tmpl "$1" < /dev/null; }
# A saved list of packages counts only if it names the digest of the image.
match() { grep -qs "$digest" "$list" && known "sbom:$list" > found; }

# A scan that finds nothing proves nothing if Grype no longer knows that log4j is exploited.
known pkg:maven/org.apache.logging.log4j/log4j-core@2.14.1 | grep -q CVE-2021-44228

wget -qO metrics http://monitoring-kube-state-metrics.monitoring:8080/metrics
grep -oE 'image_id="[^"]+"' metrics | cut -d'"' -f2 | sort -u > images
echo "running images: $(wc -l < images)"
[ -s images ]

mkdir -p /cache/sbom
for list in /cache/sbom/*; do grep -q "${list##*/}" images || rm -f "$list"; done
# Newer Grype versions recognize more packages, so the two oldest lists are made again every day.
oldest=$(ls -t /cache/sbom | tail -n 2)

failed=0
while read -r image; do
  digest=${image##*:}
  list=/cache/sbom/$digest
  if echo "$oldest" | grep -q "$digest" || ! match; then
    echo "downloading $image"
    /grype -o cyclonedx-json --file "$list.new" "registry:$image" < /dev/null && mv "$list.new" "$list" || failed=1
    match || { echo "could not scan $image"; failed=1; continue; }
  fi
  grep -q CVE- found || continue
  # The list does not say which functions a Go program contains. The image does, so it decides.
  known "registry:$image" > direct && mv direct found || failed=1
  grep CVE- found | sort -u > findings
  [ -s findings ] || continue
  echo "$image"
  cat findings
  # Names come from the scanned image, so only harmless characters may reach the message.
  # Every daily scan extends the alert; it ends by itself once the image is gone or fixed.
  wget -qO /dev/null --header 'Content-Type: application/json' --post-data '[{
    "labels": {"alertname": "KnownExploitedImage", "severity": "warning", "namespace": "image-scan", "image": "'"$image"'"},
    "annotations": {
      "summary": "'"${image%@*}"' has a known exploited vulnerability",
      "description": "'"$(tr -cd 'a-zA-Z0-9@:/._+~, \n-' < findings | awk '{printf "%s\\n", $0}')"'Check Renovate for an update."
    },
    "endsAt": "'"$(date -u -d "@$(($(date +%s) + 26 * 3600))" +%FT%TZ)"'"
  }]' http://monitoring-kube-prometheus-alertmanager.monitoring:9093/api/v2/alerts
done < images
exit $failed

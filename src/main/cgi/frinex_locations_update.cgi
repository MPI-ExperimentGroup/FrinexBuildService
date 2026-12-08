#!/bin/bash
#
# Copyright (C) 2022 Max Planck Institute for Psycholinguistics
#
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License
# as published by the Free Software Foundation; either version 2
# of the License, or (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program; if not, write to the Free Software
# Foundation, Inc., 59 Temple Place - Suite 330, Boston, MA  02111-1307, USA.
#

#
# @since 5 April 2022 15:58 PM (creation date)
# @author Peter Withers <peter.withers@mpi.nl>
#

# This script creates nginx configuraiton fragments as static files to be served via HTTPD

echo "Content-type: text/json"
echo ""

exec 200>"/tmp/frinex_locations_update.lock"

if ! flock -n 200; then
  echo '{"status":"already running"}'
  exit 0
fi

# this | grep -v -E " 0/" \ is there to bypas docker when the services have not come up, if they are runing on tomcat they will be sent there
# serviceList="$(sudo docker service ls \
#     | grep -E "replicated" \
#     | grep -E "_admin|_web" \
#     | sed 's/_[0-9]\+$//' \
#     | grep -v -E " 0/" \
#     | sed 's/[*:]//g' | sed 's/->8080\/tcp//g')"

serviceListUnique="$(sudo docker service ls --format '{{.Name}}' \
    | grep -E "_admin|_web" \
    | sed 's/_[0-9]\+$//' \
    | sort -u)"

serviceListAll="$(sudo docker service ls --format '{{.Name}}' \
    | grep -E "_admin|_web")"

# echo "$serviceListUnique" \
#     | grep -E "_admin|_web" \
#     | grep -E "_production" \
#     | awk '{print "location /" $2 " {\n proxy_http_version 1.1;\n proxy_set_header Upgrade $http_upgrade;\n proxy_set_header Connection \"upgrade\";\n proxy_set_header Host $http_host;\n proxy_pass http://" $1 "/" $2 ";\n}\n"}' \
#     | sed 's/_production_web {/ {/g' \
#     | sed 's/_production_admin {/-admin {/g' \
#     > /usr/local/apache2/htdocs/frinex_production_locations.txt

# echo "$serviceListUnique" \
#     | grep -E "_production" \
#     | awk '{print "upstream " $1 " {\n server lux27.mpi.nl:" $6 ";\n server lux28.mpi.nl:" $6 ";\n server lux29.mpi.nl:" $6 ";\n}\n"}' \
#     > /usr/local/apache2/htdocs/frinex_production_upstreams.txt

# | awk '{print "location /" $2 "X {\n proxy_pass http://" $1 "/" $2 "X;\n proxy_set_header X-Forwarded-Prefix /" $2 "X;\n proxy_set_header X-Forwarded-Host tomcatstaging;\n proxy_set_header X-Forwarded-Proto https;\n proxy_set_header X-Forwarded-Port 443;\n}\n location /" $2 " {\n proxy_pass http://" $1 "/" $2 ";\n}\n"}' \
# echo "$serviceList" \
#     | grep -E "_admin|_web" \
#     | grep -E "_staging" \
#     | awk '{print "location /" $2 "X {\n proxy_http_version 1.1;\n proxy_set_header Upgrade $http_upgrade;\n proxy_set_header Connection \"upgrade\";\n proxy_set_header Host $http_host;\n proxy_pass http://" $1 "/" $2 "X;\n}\n"}' \
#     | sed 's/_staging_webX//g' \
#     | sed 's/_staging_adminX/-admin/g' \
#     > /usr/local/apache2/htdocs/frinex_staging_locations.txt

# echo "$serviceList" \
#     | grep -E "_staging" \
#     | awk '{print "upstream " $1 " {\n server lux27.mpi.nl:" $6 ";\n server lux28.mpi.nl:" $6 ";\n server lux29.mpi.nl:" $6 ";\n}\n"}' \
#     > /usr/local/apache2/htdocs/frinex_staging_upstreams.txt

echo "" > /usr/local/apache2/htdocs/frinex_staging_locations.v2_$$.tmp
echo "" > /usr/local/apache2/htdocs/frinex_staging_upstreams.v2_$$.tmp
echo "" > /usr/local/apache2/htdocs/frinex_production_locations.v2_$$.tmp
echo "" > /usr/local/apache2/htdocs/frinex_production_upstreams.v2_$$.tmp
echo "{" > /FrinexBuildService/artifacts/services.json.v2_$$.tmp
isFirstService=true
allServicePorts=""
allServiceNodes=""
if [ -n "$serviceListAll" ]; then
    allServicePorts=$(sudo docker service inspect --format '{{.Spec.Name}}:{{range .Endpoint.Ports}}{{.PublishedPort}} {{end}}' $serviceListAll 2>/dev/null || true)
    allServiceNodes=$(sudo docker service ps --filter "desired-state=running" --format '{{.Name}} {{.Node}}' $serviceListAll 2>/dev/null || true)
fi

for serviceName in $serviceListUnique; do
    if [[ $serviceName == *_production_admin || $serviceName == *_production_web ]]; then
        deploymentType="production"
    else
        deploymentType="staging"
    fi
    urlName=$(sed -e 's/_staging_web//' -e 's/_staging_admin/-admin/' -e 's/_production_web//' -e 's/_production_admin/-admin/' <<< "$serviceName")

    # echo -e "location ~ ^/$urlName/(public_usage_stats|public_quick_stats|public_count_stats|public_count_csv|actuator)(/|$) {\n return 403;\n}\n" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_locations.v2_$$.tmp
    # echo -e "location /$urlName {\n proxy_http_version 1.1;\n proxy_set_header Upgrade \$http_upgrade;\n proxy_set_header Connection \"upgrade\";\n proxy_set_header Host \$http_host;\n proxy_pass http://$serviceName/$urlName;\n}\n" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_locations.v2_$$.tmp

    portalUrlName=$(sed -e 's/-admin$/-portal/' <<< "$urlName")
    portalServiceName=$(sed -e 's/_admin$/_portal/' <<< "$serviceName")

    if [ "$isFirstService" = true ]; then
        isFirstService=false
    else
        echo "," >> /FrinexBuildService/artifacts/services.json.v2_$$.tmp
    fi
    echo -n "\"${serviceName}\": [" >> /FrinexBuildService/artifacts/services.json.v2_$$.tmp
    isFirstInstance=true
    upstreamEntries=""
    for instanceName in $(printf "%s\n" "$serviceListAll" | grep "^$serviceName"); do
        ports=$(echo "$allServicePorts" | grep "^${instanceName}:" | sed "s/^${instanceName}://")
        if [ -n "$ports" ]; then
            while read -r node; do
                for port in $ports; do
                    upstreamEntries+="   server $node:$port;\n"
                    if [ "$isFirstInstance" = true ]; then
                        isFirstInstance=false
                    else
                        echo "," >> /FrinexBuildService/artifacts/services.json.v2_$$.tmp
                    fi
                    echo -n "{\"node\": \"${node}\", \"port\": \"${port}\"}" >> /FrinexBuildService/artifacts/services.json.v2_$$.tmp
                done
            done < <(echo "$allServiceNodes" | grep "^${instanceName}\." | awk '{print $2}')
        fi
    done
    echo -n "]" >> /FrinexBuildService/artifacts/services.json.v2_$$.tmp

    if [ -n "$upstreamEntries" ]; then
        if [[ "$serviceName" == *_admin ]]; then
            # echo -e "location ~ ^/$urlName/(actuator/health|assignValue|completeValue|validate|mock_validate|mediaBlob|screenChange|timeStamp|metadata|tagEvent|tagPairEvent|stimulusResponse|groupEvent)$ {\n rewrite ^/$urlName/(.*)$ /$1 break; proxy_http_version 1.1;\n proxy_set_header Upgrade \$http_upgrade;\n proxy_set_header Connection \"upgrade\";\n proxy_set_header Host \$http_host;\n proxy_pass http://$serviceName;\n}\n" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_locations.v2_$$.tmp
            echo -e "location /$urlName {\n proxy_http_version 1.1;\n proxy_set_header Host \$host;\n proxy_set_header X-Forwarded-Host \$host;\n proxy_set_header X-Forwarded-Proto \$scheme;\n proxy_set_header X-Forwarded-For \$remote_addr;\n proxy_pass http://$serviceName/$urlName;\n}\n" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_locations.v2_$$.tmp
            # echo -e "location /$urlName {\n return 403;\n}\n" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_locations.v2_$$.tmp
            # TODO: replace this friendly redirect with the 403
            # echo -e "location /$urlName {\n return 302 /$portalUrlName;\n}\n" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_locations.v2_$$.tmp
            # echo -e "location /$portalUrlName {\n proxy_http_version 1.1;\n proxy_set_header X-Forwarded-Prefix /$portalUrlName;\n proxy_set_header X-Forwarded-Host \$host;\n proxy_set_header X-Forwarded-Proto \$scheme;\n proxy_set_header Upgrade \$http_upgrade;\n proxy_set_header Connection \"upgrade\";\n proxy_set_header Host \$http_host;\n proxy_pass http://$portalServiceName;\n}\n" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_locations.v2_$$.tmp
            echo -e "location /$portalUrlName/ {\n proxy_http_version 1.1;\n proxy_set_header X-Forwarded-Host \$host;\n proxy_set_header X-Forwarded-Proto \$scheme;\n proxy_set_header X-Forwarded-For \$remote_addr;\n proxy_set_header Host \$host;\n rewrite ^/$portalUrlName/?(.*)$ /$urlName/\$1 break;\n proxy_cookie_path /$urlName /$portalUrlName;\n proxy_pass http://$portalServiceName/;\n proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;\n proxy_set_header X-Forwarded-Prefix /$portalUrlName;\n}\n" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_locations.v2_$$.tmp
            # proxy_set_header X-Forwarded-Prefix /$portalUrlName;\n
        else
            echo -e "location /$urlName {\n proxy_http_version 1.1;\n proxy_set_header Upgrade \$http_upgrade;\n proxy_set_header Connection \"upgrade\";\n proxy_set_header Host \$host;\n proxy_set_header X-Forwarded-Host \$host;\n proxy_set_header X-Forwarded-Proto \$scheme;\n proxy_set_header X-Forwarded-For \$remote_addr;\n proxy_pass http://$serviceName/$urlName;\n}\n" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_locations.v2_$$.tmp
        fi
        echo "upstream ${serviceName} {" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_upstreams.v2_$$.tmp
        echo -e "$upstreamEntries" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_upstreams.v2_$$.tmp
        echo -e "}\n" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_upstreams.v2_$$.tmp
        if [[ "$serviceName" == *_admin ]]; then
            echo "upstream ${portalServiceName} {" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_upstreams.v2_$$.tmp
            echo -e "$upstreamEntries" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_upstreams.v2_$$.tmp
            echo -e "}\n" >> /usr/local/apache2/htdocs/frinex_${deploymentType}_upstreams.v2_$$.tmp
        fi
    fi
done
echo "}" >> /FrinexBuildService/artifacts/services.json.v2_$$.tmp
mv /usr/local/apache2/htdocs/frinex_staging_locations.v2_$$.tmp /usr/local/apache2/htdocs/frinex_staging_locations.txt
mv /usr/local/apache2/htdocs/frinex_staging_upstreams.v2_$$.tmp /usr/local/apache2/htdocs/frinex_staging_upstreams.txt
mv /usr/local/apache2/htdocs/frinex_production_locations.v2_$$.tmp /usr/local/apache2/htdocs/frinex_production_locations.txt
mv /usr/local/apache2/htdocs/frinex_production_upstreams.v2_$$.tmp /usr/local/apache2/htdocs/frinex_production_upstreams.txt

echo "" > /usr/local/apache2/htdocs/frinex_tomcat_staging_locations.txt
# for runningWar in $(curl -k -s https://ems15.mpi.nl/running_experiments.json | grep -E "\"" | sed "s/\"//g" |sed "s/,//g")
# do
#     if [[ ${serviceList} != *$runningWar"_staging_web"* ]]; then
#         echo -e "location /$runningWar {\n proxy_pass https://tomcatstaging/$runningWar;\n}\n" >> /usr/local/apache2/htdocs/frinex_tomcat_staging_locations.txt
#     fi
#     if [[ ${serviceList} != *$runningWar"_staging_admin"* ]]; then
#         echo -e "location /$runningWar-admin {\n proxy_pass https://tomcatstaging/$runningWar-admin;\n}\n" >> /usr/local/apache2/htdocs/frinex_tomcat_staging_locations.txt
#     fi
# done

experimentList="$(ls /FrinexBuildService/protected/*/*.war | sed 's|^/FrinexBuildService/protected/[^/]*/||g' | sed 's/\.war//g' | grep -E '_staging_admin$|_staging_web$|_production_admin$|_production_web$')"
# an admin war can be missing (eg renamed as out of date), so the admin route is also derived from the web war to let frinex_restart_experient.cgi build a new admin war
experimentList="$(echo "$experimentList"; echo "$experimentList" | grep -E '_staging_web$|_production_web$' | sed 's/_web$/_admin/')"
echo "$experimentList" | sort -u > /usr/local/apache2/htdocs/frinex_all_experiments.txt
echo "$serviceListUnique" > /usr/local/apache2/htdocs/frinex_runnning_experiments.txt
comm -2 -3 /usr/local/apache2/htdocs/frinex_all_experiments.txt /usr/local/apache2/htdocs/frinex_runnning_experiments.txt > /usr/local/apache2/htdocs/frinex_stopped_experiments.txt
#  | sed 's/_production_admin/_production-admin/g' | sed 's/_staging_admin/_staging-admin/g'
# awk 'BEGIN {printf "location ^~ ("} {printf $0 "|"} END {printf ") {\nproxy_pass https://frinexbuild:8010/cgi-bin/frinex_restart_experient.cgi?$1;\n}\n"}' /usr/local/apache2/htdocs/frinex_stopped_experiments.txt | sed 's/||/|/g' | sed 's/(|/(/g' | sed 's/|)/)/g' > /usr/local/apache2/htdocs/frinex_stopped_locations.txt

# rm /usr/local/apache2/htdocs/frinex_stopped_staging.txt
# for serviceName in "$(cat /usr/local/apache2/htdocs/frinex_stopped_experiments.txt | grep -E "_staging")"; do
#     servicePath=$(echo $serviceName | sed 's/_staging_admin$/-admin/g' | sed 's/_staging_web$//g')
#     echo "location /$servicePath {\nproxy_pass https://frinexbuild:8010/cgi-bin/frinex_restart_experient.cgi?$serviceName;\n}\n" >> /usr/local/apache2/htdocs/frinex_stopped_staging.txt
# done;

# rm /usr/local/apache2/htdocs/frinex_stopped_production.txt
# for serviceName in "$(cat /usr/local/apache2/htdocs/frinex_stopped_experiments.txt | grep -E "_production")"; do
#     servicePath=$(echo $serviceName | sed 's/_production_admin$/-admin/g' | sed 's/_production_web$//g')
#     echo "location /$servicePath {\nproxy_pass https://frinexbuild:8010/cgi-bin/frinex_restart_experient.cgi?$serviceName;\n}\n" >> /usr/local/apache2/htdocs/frinex_stopped_production.txt
# done;

# note that these locations use a trailing /  so that partial matches do not match an experiment with a shorter name
cat /usr/local/apache2/htdocs/frinex_stopped_experiments.txt \
    | grep -E "_staging_admin$|_staging_web$" \
    | awk '{print "location /" $0 " {\nproxy_pass http://frinexbuild:8010/cgi/frinex_restart_experient.cgi?" $0 "&;\n}\n"}' \
    | sed 's|_staging_web {|/ {|g' \
    | sed 's|_staging_admin {|-admin/ {|g' \
    > /usr/local/apache2/htdocs/frinex_stopped_staging.txt

cat /usr/local/apache2/htdocs/frinex_stopped_experiments.txt \
    | grep -E "_production_admin$|_production_web$" \
    | awk '{print "location /" $0 " {\nproxy_pass http://frinexbuild:8010/cgi/frinex_restart_experient.cgi?" $0 "&;\n}\n"}' \
    | sed 's|_production_web {|/ {|g' \
    | sed 's|_production_admin {|-admin/ {|g' \
    > /usr/local/apache2/htdocs/frinex_stopped_production.txt

    # | sed 's|_production_web {|(/.*)?$ {|g' \
    # | sed 's|_production_admin {|-admin(/.*)?$ {|g' \

# update the services.json file which is used by the build listing and the munin plugins
sudo docker service ls | grep -E "_admin|_web" | sed 's/->8080\/tcp//g' | sed 's/[*:]//g' | awk '{print "\"" $2 "\": {\"replicas\": \"" $4 "\", \"port\":\"" $6 "\"},"}' | sed '$ s/,$/\}/g' | sed '1 s/^"/\{"/g' > /FrinexBuildService/artifacts/services.json;

echo '{"status": "ok"}'

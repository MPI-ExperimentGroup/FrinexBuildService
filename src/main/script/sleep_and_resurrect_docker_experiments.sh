
# TODO: based on the lastParticipantSeen set the experiments to sleep by docker service rm
# TODO: based on the nginx upstreams backup requests restart the docker services from the protected directory

#https://frinexproduction.mpi.nl/stairs4words2public-admin/public_usage_stats

# {"firstDeploymentAccessed":"2022-02-22T18:00:44.225+00:00","totalDeploymentsAccessed":6,"totalPageLoads":14,"totalParticipantsSeen":1,"totalStimulusResponses":18,"totalMediaResponses":0,"totalDeletionEvents":0,"firstParticipantSeen":"2022-02-22T18:00:45.637+00:00","lastParticipantSeen":"2024-03-06T11:38:54.455+00:00","participantsFirstAndLastSeen":[["2022-02-22T18:00:45.637+00:00","2024-03-06T11:38:54.455+00:00"]],"sessionFirstAndLastSeen":[["2022-02-22T18:00:44.619+00:00","2024-03-06T11:39:13.819+00:00"],["2023-09-29T10:57:46.272+00:00","2023-09-29T10:57:46.272+00:00"],["2024-01-31T10:16:44.906+00:00","2024-01-31T10:16:44.906+00:00"],["2024-01-31T10:33:03.410+00:00","2024-01-31T10:33:03.410+00:00"],["2024-03-06T11:38:36.152+00:00","2024-03-06T11:38:36.152+00:00"]]}
# "lastParticipantSeen":"2024-03-06T11:38:54.455+00:00"

#b55427ef0739:/FrinexBuildService$ ls protected/wfna_s1_4/wfna_s1_4_production_admin*
#protected/wfna_s1_4/wfna_s1_4_production_admin.Docker  protected/wfna_s1_4/wfna_s1_4_production_admin.war

#docker run -v buildServerTarget:/FrinexBuildService/artifacts -v protectedDirectory:/FrinexBuildService/protected --rm -it frinexbuild:latest bash

#sudo docker service rm with_stimulus_example_staging_admin;  // this might not be a smooth transition to rm first, but at this point we do not know if there is an existing service to use service update
#sudo docker service create --name with_stimulus_example_staging_admin --replicas=1 --limit-cpu="2.0" --limit-memory=2048m -d -p 8080 lux27.mpi.nl/with_stimulus_example_staging_admin:stable;

# TODO: when an experiment has been resurrected a record can be sent to the screen views table about the restart which can also update the lastParticipantSeen date
# https://<frinexbuild>/cgi-bin/frinex_restart_experient.cgi
# http://<frinexbuild>:8010/frinex_stopped_experiments.txt
# http://<frinexbuild>/frinex_restart_experient.log

# staging services run for debug/draft/staging/production; production services run for production only
# experiments before their publishDate are excluded, after their expiryDate only the admin is kept
today=$(date +%Y-%m-%d)
# frinexproduction.mpi.nl is the legacy tomcat server; change this to frinexproduction.mpi.nl once it has been switched to the swarm
productionSwarmHost="frinexproductiontest.mpi.nl"
recentUseDates="$(date -d "$(date +%Y-%m-01) -5 month" +%Y-%m)|$(date -d "$(date +%Y-%m-01) -4 month" +%Y-%m)|$(date -d "$(date +%Y-%m-01) -3 month" +%Y-%m)|$(date -d "$(date +%Y-%m-01) -2 month" +%Y-%m)|$(date -d "$(date +%Y-%m-01) -1 month" +%Y-%m)|$(date -d "$(date +%Y-%m-01) -0 month" +%Y-%m)"
recentUseEpochStart=$(date -d "$(date +%Y-%m-01) -5 month" +%s)
# some admin builds serialise dates as ISO strings and others as epoch seconds, so both are checked
has_recent_use() {
    grep -qE "sessionFirstAndLastSeen.*\]\]" "$1" 2>/dev/null || return 1
    grep -qE "sessionFirstAndLastSeen.*($recentUseDates).*\]\]" "$1" && return 0
    grep -oE "sessionFirstAndLastSeen.*" "$1" | grep -oE "[0-9]{10}(\.[0-9]+)?" | awk -v start="$recentUseEpochStart" '$1 >= start { found = 1; exit } END { exit !found }'
}
# a complete usage stats response has the session list as its last key, closed by the final brace
# a truncated response must not be saved or used to decide that a service can be stopped
is_complete_stats() {
    [[ -s "$1" ]] || return 1
    grep -q "sessionFirstAndLastSeen" "$1" 2>/dev/null || return 1
    local ending
    ending=$(tail -c 16 "$1" | tr -d ' \r\n')
    [[ "$ending" == *']]}' || "$ending" == *'[]}' ]]
}
# a saved stats file that was cut off (it does not end with the closing brace) says nothing about recent use
is_truncated_stats() {
    [[ -s "$1" ]] || return 1
    [[ "$(tail -c 16 "$1" | tr -d ' \r\n' | tail -c 1)" != "}" ]]
}
# usage: request_restart <serviceName> <starting|updating>; each service is requested at most once per run
request_restart() {
    if [[ "$restartRequested" == *" $1 "* ]]; then
        echo "$1 restart already requested"
        return
    fi
    restartRequested="$restartRequested $1 "
    if [[ "$2" == "starting" ]]; then
        ((needsStarting++))
        [[ "$1" == *_staging_* ]] && ((needsStartingStaging++))
        [[ "$1" == *_production_* ]] && ((needsStartingProduction++))
    else
        ((needsUpdating++))
        [[ "$1" == *_staging_* ]] && ((needsUpdatingStaging++))
        [[ "$1" == *_production_* ]] && ((needsUpdatingProduction++))
    fi
    curl "http://frinexbuild:8010/cgi/frinex_restart_experient.cgi?$1"
}
# an expired experiment keeps its admin (to access the collected data) but its web component is not run
is_expired_experiment() {
    local expiry
    expiry=$(grep -m1 -o 'expiryDate="[^"]*"' "/FrinexBuildService/artifacts/$1/$1.xml" 2>/dev/null | sed 's/expiryDate="\(.*\)"/\1/')
    [[ "$expiry" && "$today" > "$expiry" ]]
}
serviceNameArray=$(find /FrinexBuildService/artifacts -name "*.xml" -type f -print0 2>/dev/null | \
    xargs -0 awk '
        FNR == 1 { inDep = 0; buf = ""; found = 0 }
        !found && /[[:space:]]*<deployment/ { inDep = 1; buf = "" }
        inDep { buf = buf " " $0 }
        inDep && />/ {
            inDep = 0
            if (!found && index(buf, "state=\"") > 0) {
                found = 1
                n = FILENAME; sub(/.*\//, "", n); sub(/\.xml$/, "", n)
                state = substr(buf, index(buf, "state=\"") + 7)
                state = substr(state, 1, index(state, "\"") - 1)
                publishDate = ""
                if (index(buf, "publishDate=\"") > 0) {
                    publishDate = substr(buf, index(buf, "publishDate=\"") + 13)
                    publishDate = substr(publishDate, 1, index(publishDate, "\"") - 1)
                }
                expiryDate = ""
                if (index(buf, "expiryDate=\"") > 0) {
                    expiryDate = substr(buf, index(buf, "expiryDate=\"") + 12)
                    expiryDate = substr(expiryDate, 1, index(expiryDate, "\"") - 1)
                }
                print n, state, publishDate, expiryDate
            }
        }
    ' | while IFS=" " read -r experimentName deploymentState publishDate expiryDate; do
        [[ "$publishDate" && "$today" < "$publishDate" ]] && continue
        # expired experiments keep their admin but not their web component (see is_expired_experiment)
        [[ "$expiryDate" && "$today" > "$expiryDate" ]] && echo "${experimentName} expired on ${expiryDate}, the admin is kept and the web component is not run" >&2
        case "$deploymentState" in
            debug|draft|staging|production)
                echo "${experimentName}_staging_admin" ;;
        esac
        [[ "$deploymentState" == "production" ]] && echo "${experimentName}_production_admin"
    done | sort | uniq)
totalConsidered=0
canBeTerminated=0
hasRecentUse=0
recentyStarted=0
unusedNewHealthy=0
needsStarting=0
needsUpdating=0

totalConsideredStaging=0
canBeTerminatedStaging=0
hasRecentUseStaging=0
recentyStartedStaging=0
unusedNewHealthyStaging=0
needsStartingStaging=0
needsUpdatingStaging=0

totalConsideredProduction=0
canBeTerminatedProduction=0
hasRecentUseProduction=0
recentyStartedProduction=0
unusedNewHealthyProduction=0
needsStartingProduction=0
needsUpdatingProduction=0

proxyStagingWebChecked=0
proxyStagingWebHealthy=0
proxyProductionWebChecked=0
proxyProductionWebHealthy=0
proxyStagingAdminChecked=0
proxyStagingAdminHealthy=0
proxyProductionAdminChecked=0
proxyProductionAdminHealthy=0

# during the tomcat to docker change over we are testing the production test URL here
proxyProductionTestWebChecked=0
proxyProductionTestWebHealthy=0
proxyProductionTestAdminChecked=0
proxyProductionTestAdminHealthy=0

fileInNeedOfSync=""
restartRequested=" "

# experiments with a sessionFirstAndLastSeen record matching the following months regex will be kept running
echo "recentUseDates $recentUseDates"
for serviceName in $serviceNameArray; do
    ((totalConsidered++))
    if [[ "$serviceName" == *"_staging_web" || "$serviceName" == *"_staging_admin" ]]; then
        isStaging=1
    else
        isStaging=0
    fi
    if [[ "$serviceName" == *"_production_web" || "$serviceName" == *"_production_admin" ]]; then
        isProduction=1
    else
        isProduction=0
    fi
    totalConsideredStaging=$(( $totalConsideredStaging + $isStaging ))
    totalConsideredProduction=$(( $totalConsideredProduction + $isProduction ))
    echo "serviceName $serviceName"
    adminServiceName=$(echo "$serviceName" | sed 's/_web$/_admin/g')
    webServiceName=$(echo "$adminServiceName" | sed 's/_admin$/_web/g')
    adminContextPath=$(echo "$serviceName" | sed -E 's/(_staging_web$|_staging_admin$|_production_web$|_production_admin$)/-admin/g')
    webContextPath=$(echo "$serviceName" | sed -E 's/(_staging_web$|_staging_admin$|_production_web$|_production_admin$)//g')
    experimentArtifactsDirectory=$(echo "$serviceName" | sed -E 's/(_staging_web$|_staging_admin$|_production_web$|_production_admin$)//g')
    actualServiceInfo=$(sudo docker service ls --format '{{.Name}} {{.Replicas}}' | grep -Ei "^${serviceName}[_0-9]* " | head -1)
    actualServiceName=$(echo "$actualServiceInfo" | awk '{print $1}')
    serviceIsRunning=0
    if [[ "$actualServiceName" ]]; then
        runningReplicas=$(echo "$actualServiceInfo" | awk -F'[ /]' '{print $2}')
        [[ "$runningReplicas" -gt 0 ]] 2>/dev/null && serviceIsRunning=1
    fi
    if [[ $serviceIsRunning -eq 0 ]]; then
        usageStatsJson="/FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.json"
        if [[ ! -f "$usageStatsJson" && -f "/FrinexBuildService/artifacts/$experimentArtifactsDirectory/${experimentArtifactsDirectory}_validation_error.txt" ]]; then
            # the build service writes this file while the latest xml fails validation, the experiment cannot be built so there is nothing to start
            echo "${adminServiceName} is not running and its xml failed validation, not requesting start"
        elif [[ ! -f "$usageStatsJson" ]]; then
            ((recentyStarted++))
            recentyStartedStaging=$(( $recentyStartedStaging + $isStaging ))
            recentyStartedProduction=$(( $recentyStartedProduction + $isProduction ))
            echo 'not running and no usage stats found, possibly newly deployed, requesting start'
            request_restart "${adminServiceName}" starting
        elif is_truncated_stats "$usageStatsJson"; then
            echo "${adminServiceName} is not running and its saved usage stats are incomplete, requesting start to refresh them"
            request_restart "${adminServiceName}" starting
        elif has_recent_use "$usageStatsJson"; then
            echo "${adminServiceName} has recent use but is not running, requesting start"
            request_restart "${adminServiceName}" starting
        else
            # ((canBeTerminated++))
            # canBeTerminatedStaging=$(( $canBeTerminatedStaging + $isStaging ))
            # canBeTerminatedProduction=$(( $canBeTerminatedProduction + $isProduction ))
            echo "${adminServiceName} not running and no recent use, leaving stopped"
            if [[ "$actualServiceName" ]]; then
                echo "${actualServiceName} has 0 replicas and no recent use, removing from swarm"
                sudo docker service ls --format '{{.Name}}' | grep -Ei "^${adminServiceName}[_0-9]*$" | xargs -r sudo docker service rm
                sudo docker service ls --format '{{.Name}}' | grep -Ei "^${webServiceName}[_0-9]*$" | xargs -r sudo docker service rm
            fi
        fi
        echo ""
        continue
    fi
    updatedAt=$(sudo docker service inspect --format '{{.UpdatedAt}}' "${actualServiceName}")
    echo "updatedAt $updatedAt"
    # note that this ignores the seconds already passed in the current minute by rounding it to YYYYMMDD HH:MM
    secondsSince1970=$(date +%s -d "${updatedAt:0:16}")
    # echo "secondsSince1970 $secondsSince1970"
    if [[ ! "$secondsSince1970" ]]; then
        ((recentyStarted++))
        recentyStartedStaging=$(( $recentyStartedStaging + $isStaging ))
        recentyStartedProduction=$(( $recentyStartedProduction + $isProduction ))
        echo ""
        echo 'recenty started, date not found';
    else
        daysSinceStarted=$((($(date +%s) - $secondsSince1970)/60/60/24))
        hoursSinceStarted=$((($(date +%s) - $secondsSince1970)/60/60))
        minutesSinceStarted=$((($(date +%s) - $secondsSince1970)/60))
        echo "daysSinceStarted $daysSinceStarted, hoursSinceStarted $hoursSinceStarted, minutesSinceStarted $minutesSinceStarted"
        if (( $minutesSinceStarted > 60 )); then
            # echo "considering: $serviceName"
            # echo "adminServiceName: $adminServiceName"
            # echo "adminContextPath: $adminContextPath"
            # echo "webServiceName: $webServiceName"
            # echo "webContextPath: $webContextPath"
            # echo "artifactsDirectory: $experimentArtifactsDirectory"
            # servicePortNumber=$(sudo docker service inspect --format "{{.Endpoint.Ports}}" $adminServiceName | awk '{print $4}')
            # echo "servicePortNumber: $servicePortNumber"
            # if [[ "$servicePortNumber" ]]; then
                sudo chown -R frinex:www-data /FrinexBuildService/artifacts/$experimentArtifactsDirectory/
                sudo chmod -R ug+rwx /FrinexBuildService/artifacts/$experimentArtifactsDirectory/
                
                # check the service connection throught the proxy
                if [[ "$serviceName" == *"_production_admin" ]]; then
                    echo production; 
                    ((proxyProductionWebChecked++))
                    ((proxyProductionAdminChecked++))
                    # the tomcat and swarm admins share the same database, so the usage stats are taken from the swarm admin
                    curl -k --silent https://$productionSwarmHost/$adminContextPath/public_usage_stats > /FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.temp
                    headerResult=$(curl -k --silent -o /dev/null -w '%{content_type}' --connect-timeout 1 --max-time 1 https://frinexproduction.mpi.nl/$webContextPath/actuator/health)
                    if [[ "$headerResult" == *"json"* ]]; then
                        ((proxyProductionWebHealthy++))
                    else
                        echo "Not proxyProductionWebHealthy $webContextPath"
                    fi
                    if curl -k --silent --connect-timeout 5 --max-time 30 https://frinexproduction.mpi.nl/$adminContextPath/public_usage_stats | grep -q "sessionFirstAndLastSeen"; then
                        ((proxyProductionAdminHealthy++))
                    else
                        echo "Not proxyProductionAdminHealthy $adminContextPath"
                    fi
                    # START during the tomcat to docker change over we are testing the production test URL here
                    ((proxyProductionTestWebChecked++))
                    ((proxyProductionTestAdminChecked++))
                    headerResult=$(curl -k --silent -o /dev/null -w '%{content_type}' --connect-timeout 1 --max-time 1 https://$productionSwarmHost/$webContextPath/actuator/health)
                    if [[ "$headerResult" == *"json"* ]]; then
                        ((proxyProductionTestWebHealthy++))
                    else
                        echo "Not proxyProductionTestWebHealthy $webContextPath"
                    fi
                    headerResult=$(curl -k --silent -o /dev/null -w '%{content_type}' --connect-timeout 5 --max-time 10 https://$productionSwarmHost/$adminContextPath/actuator/health)
                    if [[ "$headerResult" == *"json"* ]]; then
                        ((proxyProductionTestAdminHealthy++))
                    else
                        echo "Not proxyProductionTestAdminHealthy $adminContextPath"
                        if has_recent_use "/FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.json"; then
                            echo "$adminServiceName requesting start up"
                            request_restart "$adminServiceName" starting
                        fi
                    fi
                    # END during the tomcat to docker change over we are testing the production test URL here
                else 
                    echo staging;
                    ((proxyStagingWebChecked++))
                    ((proxyStagingAdminChecked++))
                    curl -k --silent https://frinexstaging.mpi.nl/$adminContextPath/public_usage_stats > /FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.temp
                    headerResult=$(curl -k --silent -o /dev/null -w '%{content_type}' --connect-timeout 1 --max-time 1 https://frinexstaging.mpi.nl/$webContextPath/actuator/health)
                    if [[ "$headerResult" == *"json"* ]]; then
                        ((proxyStagingWebHealthy++))
                    else
                        echo "Not proxyStagingWebHealthy $webContextPath"
                    fi
                    if grep -q "sessionFirstAndLastSeen" /FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.temp 2>/dev/null; then
                        ((proxyStagingAdminHealthy++))
                    else
                        echo "Not proxyStagingAdminHealthy $adminContextPath"
                        echo "$adminServiceName requesting rebuild"
                        request_restart "$adminServiceName" starting
                    fi
                fi
                # end check the service connection throught the proxy
            # else
            #     echo "servicePortNumber not found so using the last known public_usage_stats"
            # fi
            # cat /FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.temp
            # echo ""
            echo ""
            if is_complete_stats "/FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.temp" && has_recent_use "/FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.temp"; then
                ((hasRecentUse++))
                hasRecentUseStaging=$(( $hasRecentUseStaging + $isStaging ))
                hasRecentUseProduction=$(( $hasRecentUseProduction + $isProduction ))
                echo 'recent use detected';
                mv -f /FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.temp /FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.json
                fileInNeedOfSync="$fileInNeedOfSync /FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.json"
                # wakeResult=$(curl -k --silent http://frinexbuild.mpi.nl:8010/cgi/frinex_restart_experient.cgi?$webServiceName)
                # echo "wakeResult: $wakeResult"
            else
                # this section will terminate both the admin and web services for this experiment
                # only a complete JSON response (see is_complete_stats) can show that there is no recent use, if so then wait until the service is N days old otherwise terminate it
                if is_complete_stats "/FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.temp"; then
                    mv -f /FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.temp /FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.json
                    fileInNeedOfSync="$fileInNeedOfSync /FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.json"
                    if (( $daysSinceStarted < 14 )); then 
                        ((unusedNewHealthy++))
                        unusedNewHealthyStaging=$(( $unusedNewHealthyStaging + $isStaging ))
                        unusedNewHealthyProduction=$(( $unusedNewHealthyProduction + $isProduction ))
                        echo 'recenty started, unused but healthy'; 
                        echo ""
                        # wakeResult=$(curl -k --silent http://frinexbuild.mpi.nl:8010/cgi/frinex_restart_experient.cgi?$webServiceName)
                        # echo "wakeResult: $wakeResult"
                    else
                        ((canBeTerminated++))
                        canBeTerminatedStaging=$(( $canBeTerminatedStaging + $isStaging ))
                        canBeTerminatedProduction=$(( $canBeTerminatedProduction + $isProduction ))
                        # echo "adminServiceName: $adminServiceName"
                        # sudo docker service rm "$adminServiceName"
                        sudo docker service ls --format '{{.Name}}' | grep -Ei "^${adminServiceName}[_0-9]*" | xargs -r sudo docker service rm
                        # echo "webServiceName: $webServiceName"
                        # sudo docker service rm "$webServiceName"
                        sudo docker service ls --format '{{.Name}}' | grep -Ei "^${webServiceName}[_0-9]*" | xargs -r sudo docker service rm
                        echo ""
                        echo 'no recent use so can be terminated';
                    fi
                else
                    rm -f /FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.temp
                    # the swarm admin is health checked and restarted above (productionSwarmHost / frinexstaging), so an incomplete or failed stats fetch only means the stats are not updated
                    echo 'admin usage stats incomplete or not available, keeping the last known usage stats';
                fi
            fi
            # if its not been shutdown then check the web component and kill if not healthy (we could "service update --force" but that might keep repeating)
            # webPortNumber=$(sudo docker service inspect --format "{{.Endpoint.Ports}}" $webServiceName | awk '{print $4}')
            # if [[ "$webPortNumber" ]]; then
            if is_expired_experiment "$experimentArtifactsDirectory"; then
                echo "expired experiment, web component not checked"
            else
            if [[ $webServiceName == *_production_web ]]; then
                swarmProxyHost="$productionSwarmHost"
            else
                swarmProxyHost="frinexstaging.mpi.nl"
            fi
            healthResult=$(curl -k --silent -H 'Content-Type: application/json' https://${swarmProxyHost}/${webContextPath}/actuator/health)
            if [[ $healthResult == *"\"status\":\"UP\""* ]]; then
                echo "web component OK"
            else
                echo "healthResult: $healthResult"
                if has_recent_use "/FrinexBuildService/artifacts/$experimentArtifactsDirectory/$serviceName-public_usage_stats.json"; then
                    echo ""
                    echo "broken web component, requesting restart";
                    request_restart "$webServiceName" updating
                fi
            fi
            fi
            # else
            #     ((needsUpdating++))
            #     echo "starting web componet"
            #     curl "http://frinexbuild:8010/cgi/frinex_restart_experient.cgi?$webServiceName"
            # fi
        else
            ((recentyStarted++))
            recentyStartedStaging=$(( $recentyStartedStaging + $isStaging ))
            recentyStartedProduction=$(( $recentyStartedProduction + $isProduction ))
            echo ""
            echo 'recenty started, waiting for startup'; 
        fi
    fi
    echo ""
done

echo "starting missing services"
serviceNameList=" $(echo $serviceNameArray) "
serviceNameUpdatedArray=$(sudo docker service ls --format '{{.Name}}' | sed -E 's/_web([_0-9]+)?$/_web/' | sed -E 's/_admin([_0-9]+)?$/_admin/' | grep -E "_staging_web$|_production_web|_staging_admin$|_production_admin$" | sort | uniq)
for expectedServiceName in $(for statsFile in /FrinexBuildService/artifacts/*/*_admin-public_usage_stats.json; do has_recent_use "$statsFile" && echo "$statsFile"; done | awk -F '/' '{print $5}' | sed 's/_admin-public_usage_stats.json//g'); do
    echo "expectedServiceName: $expectedServiceName"
    # services outside serviceNameArray (undeployed, unpublished or not in this stage) would be stopped again by the excluded services check below
    # expired experiments with recent use are already kept in serviceNameArray
    if [[ "$serviceNameList" != *" ${expectedServiceName}_admin "* ]]; then
        echo "${expectedServiceName} has recent use but is not in the current deployments, not starting"
        continue
    fi
    if [[ $serviceNameUpdatedArray == *"${expectedServiceName}_admin"* ]]; then
        echo "${expectedServiceName}_admin OK"
    else
        echo "${expectedServiceName}_admin requesting start up"
        request_restart "${expectedServiceName}_admin" starting
    fi
    if is_expired_experiment "${expectedServiceName%_*}"; then
        echo "${expectedServiceName}_web not started, the experiment has expired"
    elif [[ $serviceNameUpdatedArray == *"${expectedServiceName}_web"* ]]; then
        echo "${expectedServiceName}_web OK"
    else
        echo "${expectedServiceName}_web requesting start up"
        request_restart "${expectedServiceName}_web" starting
    fi
done

echo "stopping web components of expired experiments"
for runningWebName in $(echo "$serviceNameUpdatedArray" | grep -E "_web$"); do
    expiredDirectory=$(echo "$runningWebName" | sed -E 's/_(staging|production)_web$//')
    if is_expired_experiment "$expiredDirectory"; then
        echo "$runningWebName belongs to an expired experiment, stopping"
        ((canBeTerminated++))
        sudo docker service ls --format '{{.Name}}' | grep -Ei "^${runningWebName}[_0-9]*$" | xargs -r sudo docker service rm
    fi
done

echo "stopping excluded services"
# serviceNameArray only includes expired experiments whose saved usage stats show recent use, and those stats are only refreshed for services in serviceNameArray
# so before stopping an excluded service its stats are refreshed from its running admin, and it is kept if it has recent use or was started within the last hour
runningServiceList=" $(echo $serviceNameUpdatedArray) "
excludedChecked=" "
excludedKept=" "
excludedHeld=" "
for runningServiceName in $serviceNameUpdatedArray; do
    runningAdminName=$(echo "$runningServiceName" | sed 's/_web$/_admin/g')
    [[ "$serviceNameList" == *" $runningAdminName "* ]] && continue
    excludedDirectory=$(echo "$runningAdminName" | sed -E 's/_(staging|production)_admin$//')
    excludedStatsJson="/FrinexBuildService/artifacts/$excludedDirectory/$runningAdminName-public_usage_stats.json"
    if [[ "$excludedChecked" != *" $runningAdminName "* ]]; then
        excludedChecked="$excludedChecked$runningAdminName "
        # only query a running admin, a request to a stopped admin would be routed to frinex_restart_experient.cgi and start it
        if [[ "$runningServiceList" == *" $runningAdminName "* ]]; then
            if [[ "$runningAdminName" == *_production_admin ]]; then
                excludedHost="$productionSwarmHost"
            else
                excludedHost="frinexstaging.mpi.nl"
            fi
            sudo chown -R frinex:www-data /FrinexBuildService/artifacts/$excludedDirectory/
            sudo chmod -R ug+rwx /FrinexBuildService/artifacts/$excludedDirectory/
            curl -k --silent --connect-timeout 5 --max-time 60 "https://$excludedHost/$excludedDirectory-admin/public_usage_stats" > "$excludedStatsJson.temp"
            if is_complete_stats "$excludedStatsJson.temp"; then
                mv -f "$excludedStatsJson.temp" "$excludedStatsJson"
                fileInNeedOfSync="$fileInNeedOfSync $excludedStatsJson"
            else
                rm -f "$excludedStatsJson.temp"
                # a running admin that gives no complete usage stats cannot be judged as unused
                excludedHeld="$excludedHeld$runningAdminName "
            fi
        fi
        has_recent_use "$excludedStatsJson" && excludedKept="$excludedKept$runningAdminName "
        # a saved stats file that is itself incomplete cannot be used to decide on removal either
        is_truncated_stats "$excludedStatsJson" && excludedHeld="$excludedHeld$runningAdminName "
    fi
    if [[ "$excludedKept" == *" $runningAdminName "* ]]; then
        echo "$runningServiceName excluded from serviceNameArray but has recent use, keeping"
        continue
    fi
    if [[ "$excludedHeld" == *" $runningAdminName "* ]]; then
        echo "$runningServiceName excluded from serviceNameArray but its usage stats are incomplete or not available, keeping"
        continue
    fi
    minutesSinceUpdated=""
    for instanceName in $(sudo docker service ls --format '{{.Name}}' | grep -Ei "^${runningServiceName}[_0-9]*$"); do
        instanceUpdatedAt=$(sudo docker service inspect --format '{{.UpdatedAt}}' "$instanceName")
        instanceMinutes=$(( ($(date +%s) - $(date +%s -d "${instanceUpdatedAt:0:16}")) / 60 ))
        [[ -z "$minutesSinceUpdated" || $instanceMinutes -lt $minutesSinceUpdated ]] && minutesSinceUpdated=$instanceMinutes
    done
    if [[ "$minutesSinceUpdated" && $minutesSinceUpdated -le 60 ]]; then
        echo "$runningServiceName excluded from serviceNameArray but started $minutesSinceUpdated minutes ago, waiting"
        continue
    fi
    ((canBeTerminated++))
    echo "$runningServiceName excluded from serviceNameArray, stopping"
    sudo docker service ls --format '{{.Name}}' | grep -Ei "^${runningServiceName}[_0-9]*" | xargs -r sudo docker service rm
done

if (( $canBeTerminated > 0 || $needsStarting > 0 || $needsUpdating > 0 )); then
    curl -k PROXY_UPDATE_TRIGGER
fi

# docker logs -f frinex_service_manager | grep -B 10 -E "(requesting|starting|updating|broken|terminated)"

date
echo ""
echo "totalConsidered: $totalConsidered"
echo "canBeTerminated: $canBeTerminated"
echo "recentyStarted: $recentyStarted"
echo "unusedNewHealthy: $unusedNewHealthy"
echo "hasRecentUse: $hasRecentUse"
echo "needsUpdating: $needsUpdating"
echo "needsStarting: $needsStarting"

echo "start generate some data for Grafana"
echo "{" > /FrinexBuildService/artifacts/grafana_stats_temp.json
for serviceStatsFile in $(ls /FrinexBuildService/artifacts/*/*_admin-public_usage_stats.json); do
    serviceStatsName=$(echo "$serviceStatsFile" | sed "s|.*/||g" | sed "s/-public_usage_stats.json//g"); 
    echo "$serviceStatsName"
    echo "\"$serviceStatsName\":" >> /FrinexBuildService/artifacts/grafana_stats_temp.json
    if [ -s $serviceStatsFile ]; then
        cat $serviceStatsFile >> /FrinexBuildService/artifacts/grafana_stats_temp.json
    else
        echo "{\"noData\": true}" >> /FrinexBuildService/artifacts/grafana_stats_temp.json
    fi
    echo "," >> /FrinexBuildService/artifacts/grafana_stats_temp.json
done
echo "\"date\": \"$(date)\"," >> /FrinexBuildService/artifacts/grafana_stats_temp.json
echo "\"totalConsidered\": $totalConsidered," >> /FrinexBuildService/artifacts/grafana_stats_temp.json
echo "\"canBeTerminated\": $canBeTerminated," >> /FrinexBuildService/artifacts/grafana_stats_temp.json
echo "\"recentyStarted\": $recentyStarted," >> /FrinexBuildService/artifacts/grafana_stats_temp.json
echo "\"unusedNewHealthy\": $unusedNewHealthy," >> /FrinexBuildService/artifacts/grafana_stats_temp.json
echo "\"hasRecentUse\": $hasRecentUse," >> /FrinexBuildService/artifacts/grafana_stats_temp.json
echo "\"needsUpdating\": $needsUpdating," >> /FrinexBuildService/artifacts/grafana_stats_temp.json
echo "\"needsStarting\": $needsStarting" >> /FrinexBuildService/artifacts/grafana_stats_temp.json
echo "}" >> /FrinexBuildService/artifacts/grafana_stats_temp.json
mv /FrinexBuildService/artifacts/grafana_stats_temp.json /FrinexBuildService/artifacts/grafana_stats.json

echo "generating some time series data for Grafana"
echo "$(date),$totalConsidered,$canBeTerminated,$recentyStarted,$unusedNewHealthy,$hasRecentUse,$needsUpdating,$needsStarting" > /FrinexBuildService/artifacts/grafana_running_stats.temp
head -n 1000  /FrinexBuildService/artifacts/grafana_running_stats.txt >> /FrinexBuildService/artifacts/grafana_running_stats.temp
mv /FrinexBuildService/artifacts/grafana_running_stats.temp /FrinexBuildService/artifacts/grafana_running_stats.txt
fileInNeedOfSync="$fileInNeedOfSync /FrinexBuildService/artifacts/grafana_running_stats.txt"

echo "$(date),$totalConsideredStaging,$canBeTerminatedStaging,$hasRecentUseStaging,$recentyStartedStaging,$unusedNewHealthyStaging,$needsStartingStaging,$needsUpdatingStaging,$totalConsideredProduction,$canBeTerminatedProduction,$hasRecentUseProduction,$recentyStartedProduction,$unusedNewHealthyProduction,$needsStartingProduction,$needsUpdatingProduction" > /FrinexBuildService/artifacts/grafana_running_staging_production_stats.temp
head -n 1000  /FrinexBuildService/artifacts/grafana_running_staging_production_stats.txt >> /FrinexBuildService/artifacts/grafana_running_staging_production_stats.temp
mv /FrinexBuildService/artifacts/grafana_running_staging_production_stats.temp /FrinexBuildService/artifacts/grafana_running_staging_production_stats.txt
fileInNeedOfSync="$fileInNeedOfSync /FrinexBuildService/artifacts/grafana_running_staging_production_stats.txt"

echo "$(date),$proxyStagingWebChecked,$proxyStagingWebHealthy,$proxyProductionWebChecked,$proxyProductionWebHealthy,$proxyStagingAdminChecked,$proxyStagingAdminHealthy,$proxyProductionAdminChecked,$proxyProductionAdminHealthy,$proxyProductionTestWebChecked,$proxyProductionTestWebHealthy,$proxyProductionTestAdminChecked,$proxyProductionTestAdminHealthy" > /FrinexBuildService/artifacts/grafana_proxy_stats.temp
head -n 1000  /FrinexBuildService/artifacts/grafana_proxy_stats.txt >> /FrinexBuildService/artifacts/grafana_proxy_stats.temp
mv /FrinexBuildService/artifacts/grafana_proxy_stats.temp /FrinexBuildService/artifacts/grafana_proxy_stats.txt
fileInNeedOfSync="$fileInNeedOfSync /FrinexBuildService/artifacts/grafana_proxy_stats.txt"

echo "generating stats for the number of Frinex experiment services on each node in the docker swarm"
# echo -n "date" > /FrinexBuildService/artifacts/grafana_swarm_stats.temp
# for nodeName in ${1//_/ }
# do
    # echo -n "$nodeName," >> /FrinexBuildService/artifacts/grafana_swarm_stats.temp
# done
echo -n "$(date)" > /FrinexBuildService/artifacts/grafana_swarm_stats.temp
for nodeName in $(sudo docker node ls --format "{{.Hostname}}")
do
    echo -n ","$(sudo docker node ps $nodeName | grep -E "_admin|_web" | grep Running | wc -l) >> /FrinexBuildService/artifacts/grafana_swarm_stats.temp
done
echo "" >> /FrinexBuildService/artifacts/grafana_swarm_stats.temp
head -n 1000  /FrinexBuildService/artifacts/grafana_swarm_stats.txt >> /FrinexBuildService/artifacts/grafana_swarm_stats.temp
mv /FrinexBuildService/artifacts/grafana_swarm_stats.temp /FrinexBuildService/artifacts/grafana_swarm_stats.txt

echo "generating experiment stats for Grafana"
for buildType in staging production
do
    allExperimentStats=$(cat artifacts/*/*_"$buildType"_admin-public_usage_stats.json | sed 's/\"[:]/.value /g' | sed 's/[,]/\n/g' | grep -v "+" | sed 's/[\{\}"]//g' | grep -v "null" | grep -v "[\[\]]")
    # generate totals for each type
    for graphType in totalParticipantsSeen totalDeploymentsAccessed totalPageLoads totalStimulusResponses totalMediaResponses totalDeletionEvents
    do
        echo "$allExperimentStats" | grep $graphType | awk 'BEGIN{sum=0} {sum=sum+$2} END{print "total-'$graphType'.value " sum}' >> /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.temp
    done
    mv /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.current /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.previous
    mv /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.temp /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.current
    currentRow=$(cat /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.current | sed 's/.*\.value / /g' | tr '\n' ',' | sed 's/,$//g')
    echo "$(date),$currentRow" > /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.temp
    head -n 1000 /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.txt >> /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.temp
    mv /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.temp /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.txt
    fileInNeedOfSync="$fileInNeedOfSync /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.txt"
    # end generate totals for each type

    # diff the previous to values and generate the change per period graphs
    difference="$(diff --suppress-common-lines -y /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.previous /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage.current | awk '{print $1, " ", $5-$2}')"
    echo "$difference"
    # generate totals for each type
    for graphType in totalParticipantsSeen totalDeploymentsAccessed totalPageLoads totalStimulusResponses totalMediaResponses totalDeletionEvents
    do
        echo $difference | grep $graphType | awk 'BEGIN{sum=0} {sum=sum+$2} END{print "total-'$graphType'.value " sum}' >> /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage_diff.temp
    done
    mv /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage_diff.temp /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage_diff.current
    currentRow=$(cat /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage_diff.current | sed 's/.*\.value / /g' | tr '\n' ',' | sed 's/,$//g')
    echo "$(date),$currentRow" > /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage_diff.temp
    head -n 1000 /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage_diff.txt >> /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage_diff.temp
    mv /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage_diff.temp /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage_diff.txt
    fileInNeedOfSync="$fileInNeedOfSync /FrinexBuildService/artifacts/grafana_experiment_"$buildType"_usage_diff.txt"
    # end generate totals for each type
done
echo "end generate some data for Grafana"

# synchronise the /FrinexBuildService/artifacts/*/*_admin-public_usage_stats.json and grafana files to the swarm nodes
echo "sync_file_to_swarm_nodes"
/FrinexBuildService/script/sync_file_to_swarm_nodes.sh $fileInNeedOfSync

# serviceByMemory=$(docker stats --no-stream --format "{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.CreatedAt}}" | sort -k 3 -h -r)
# echo "$serviceByMemory"
# echo "$serviceByMemory" | sed -n '2 p'


# the following lines are intended to test the server load by starting up all sleeping experiments, use with caution
# for experimentUrl in $(curl http://frinexbuild.mpi.nl:8010/frinex_stopped_experiments.txt | grep production); do curl http://frinexbuild.mpi.nl:8010/cgi/frinex_restart_experient.cgi?$experimentUrl; done;
# for experimentUrl in $(curl http://frinexbuild.mpi.nl:8010/frinex_stopped_experiments.txt | grep staging); do curl http://frinexbuild.mpi.nl:8010/cgi/frinex_restart_experient.cgi?$experimentUrl; done;

# terminate services that have failed to start up
# docker service ls | grep 0/1 | wc -l
# for deadService in $(docker service ls | grep 0/1 | awk '{print $2}'); do docker service rm $deadService; done
# docker service ls | grep 0/1 | wc -l


# https://frinexstaging.mpi.nl/with_stimulus_example_alpine-admin/public_usage_stats
# lastParticipantSeen":"2024-04-02T15:05:52.655+00:00
# "sessionFirstAndLastSeen":[["2018-12-28T19:12:52.045+00:00","2018-12-28T19:25:07.795+00:00"],["2018-12-28T19:25:16.781+00:00","2018-12-28T19:27:15.160+00:00"],["2019-01-02T10:31:22.599+00:00","2019-01-07T15:36:14.095+00:00"],["2019-01-02T10:42:18.978+00:00","2019-01-02T10:42:18.992+00:00"],["2019-01-02T10:42:30.815+00:00","2019-01-02T10:43:04.294+00:00"],["2019-01-02T13:50:44.599+00:00","2019-01-07T15:29:54.444+00:00"],["2019-01-07T15:52:14.906+00:00","2019-01-07T15:56:20.583+00:00"],["2019-01-07T15:58:36.405+00:00","2019-01-07T16:00:05.042+00:00"],["2019-01-07T16:19:24.023+00:00","2019-01-17T08:55:30.653+00:00"],["2019-01-07T16:56:09.141+00:00","2019-01-07T16:56:09.155+00:00"],["2019-01-08T16:44:59.789+00:00","2019-01-14T13:18:03.2
# $(curl https://frinexstaging.mpi.nl/with_stimulus_example_alpine-admin/public_usage_stats | grep -E 'sessionFirstAndLastSeen.*(2024).*\]\]')

date

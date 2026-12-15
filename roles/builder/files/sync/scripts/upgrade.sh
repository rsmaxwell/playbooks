#!/bin/bash

cd ~/projects/builder




#
# create the  namespace 'jenkins'
#
kubectl get namespace jenkins 1>/dev/null 2>/dev/null
result=$?
if [ ${result} -eq 0 ]; then
    echo "namepace 'jenkins' already exists"
elif [ ${result} -eq 1 ]; then
    kubectl create namespace jenkins
    result=$?
    if [ ! ${result} -eq 0 ]; then
        echo "Error: $0[${LINENO}] result: ${result}"
        echo "error creating namespace: jenkins"
        exit 1
    fi
else
    echo "Error: $0[${LINENO}]: ${result}"
    echo "error getting namespace 'jenkins'"
    exit 1
fi

#
# Make 'jenkins' the default namespace
#
doit=false
output=$(kubectl config view -o json | jq --raw-output '.contexts[].context.namespace')
result=$?
if [ ${result} -eq 0 ]; then
    if [ "${output}" = "jenkins" ]; then
        echo "the default namespace is already 'jenkins'"
    else
        doit=true
    fi
else
    doit=true
fi

if [ "$doit" = true ]; then
    echo "setting the default namespace to: jenkins"
    kubectl config set-context --current --namespace=jenkins 1>/dev/null 2>/dev/null
    result=$?
    if [ ! ${result} -eq 0 ]; then
        echo "Error: $0[${LINENO}]: ${result}"
        exit 1
    fi
fi

#
# Keep the running replica counts. Without values, "helm upgrade" reuses the values
# given at install time (create.sh: Jenkins 0, helpers 1), which would start and stop
# deployments. Scaling is done only by start.sh and stop.sh. --reset-values takes
# every other value from helm/builder/values.yaml.
#
echo "record the current replica counts"
declare -A replica_keys=(
    [jenkins]=jenkins
    [jenkins-helper]=helper
    [gradle]=gradle
    [gradle-helper]=gradle_helper
    [maven-helper]=maven_helper
    [bash-helper]=bash
)
set_args=()
for deployment in "${!replica_keys[@]}"; do
    count=$(kubectl -n jenkins get deployment "${deployment}" -o jsonpath='{.spec.replicas}' 2>/dev/null)
    if [[ "${count}" =~ ^[0-9]+$ ]]; then
        echo "    ${deployment}: ${count}"
        set_args+=(--set "replicas.${replica_keys[$deployment]}=${count}")
    else
        echo "    ${deployment}: not found; the chart value applies"
    fi
done

echo "helm upgrade the chart"
helm upgrade --reset-values "${set_args[@]}" builder helm/builder
result=$?
if [ ! ${result} -eq 0 ]; then
    echo "Error: $0[${LINENO}]: ${result}"
    echo "error installing helm chart 'builder'"
    exit 1
fi

echo "provision Gradle homes after Helm upgrade (no PVC recreation)"
./scripts/provision-gradle-homes.sh
result=$?
if [ ! ${result} -eq 0 ]; then
    echo "Error: Gradle PVC provisioning failed"
    exit 1
fi

echo "Success!"

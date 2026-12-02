#!/usr/bin/env bash
# Non-destructive Gradle PVC provisioning. Used by create, upgrade and to
# upgrade a running builder after the Ansible role has synced its files.
set -euo pipefail

builder_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd -- "$builder_dir"
namespace=jenkins
helper=gradle-helper

[[ -r files/gradle.properties && -r files/setup-gradle-home.sh ]] || {
    echo 'Missing builder Gradle provisioning inputs; run the builder Ansible role' >&2
    exit 1
}

original_replicas=$(kubectl -n "$namespace" get deployment "$helper" \
    -o jsonpath='{.spec.replicas}')
[[ "$original_replicas" =~ ^[0-9]+$ ]] || {
    echo 'Could not establish original gradle-helper replica count' >&2
    exit 1
}
scaled_up=false
pod=''
cleanup() {
    status=$?
    trap - EXIT
    if [[ -n "$pod" ]]; then
        # Do not leave rendered credentials in the helper container.
        if ! kubectl -n "$namespace" exec "$pod" -- \
            rm -f /root/gradle.properties /root/setup-gradle-home.sh; then
            echo 'WARNING: Failed to clean temporary files in gradle-helper' >&2
            if (( status == 0 )); then status=1; fi
        fi
    fi
    if [[ "$scaled_up" == true ]]; then
        if ! kubectl -n "$namespace" scale deployment "$helper" --replicas=0; then
            echo 'WARNING: Could not restore original gradle-helper replica count' >&2
            if (( status == 0 )); then status=1; fi
        fi
    fi
    exit "$status"
}
trap cleanup EXIT

if (( original_replicas == 0 )); then
    kubectl -n "$namespace" scale deployment "$helper" --replicas=1
    scaled_up=true
fi
kubectl -n "$namespace" rollout status deployment "$helper" --timeout=5m
kubectl -n "$namespace" wait pod -l app=gradle-helper \
    --for=condition=Ready --timeout=5m
pod=$(kubectl -n "$namespace" get pods -l app=gradle-helper \
    -o jsonpath='{.items[0].metadata.name}')
[[ -n "$pod" ]] || { echo 'Gradle helper pod not found' >&2; exit 1; }

kubectl -n "$namespace" cp files/setup-gradle-home.sh \
    "$pod:/root/setup-gradle-home.sh"
# Pipe secrets directly into a root-private file; never pass their contents
# through shell arguments or print them in Ansible/Jenkins logs.
kubectl -n "$namespace" exec -i "$pod" -- sh -c \
    'umask 077; cat > /root/gradle.properties' < files/gradle.properties
kubectl -n "$namespace" exec "$pod" -- \
    bash /root/setup-gradle-home.sh /root/gradle.properties

# Check modes and ownership without outputting any Gradle properties values.
kubectl -n "$namespace" exec "$pod" -- sh -c \
    'for d in .gradle-reader .gradle-responder; do test -w "/home/gradle/$d" || exit 1; test "$(stat -c %u:%g "/home/gradle/$d")" = 1000:1000 || exit 1; test "$(stat -c %a "/home/gradle/$d/gradle.properties")" = 600 || exit 1; done'
echo 'Gradle PVC provisioning complete; existing cache directories retained.'

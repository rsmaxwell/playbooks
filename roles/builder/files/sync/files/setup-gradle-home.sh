#!/usr/bin/env bash
# Configure the persistent Gradle PVC without removing existing caches.
# Input: path to the rendered Gradle properties within the helper pod.
set -euo pipefail

properties_file="${1:?Usage: setup-gradle-home.sh /root/gradle.properties}"
[[ -r "$properties_file" ]] || { echo 'Gradle properties input is missing' >&2; exit 1; }

home=/home/gradle
install -d -o 1000 -g 1000 -m 0700 "$home"

# The pre-existing .gradle home belongs to unrelated pipelines: keep it.
# The two new caches are private to the Gradle process (UID 1000).
for name in .gradle .gradle-reader .gradle-responder; do
    directory="$home/$name"
    mode=0700
    if [[ "$name" == .gradle ]]; then mode=0755; fi
    install -d -o 1000 -g 1000 -m "$mode" "$directory"

    # Install using a temporary sibling and atomic rename so live consumers
    # never observe a partially written credentials file.
    tmpfile=$(mktemp "$directory/.gradle.properties.XXXXXXXX")
    if ! install -o 1000 -g 1000 -m 0600 "$properties_file" "$tmpfile"; then
        rm -f -- "$tmpfile"
        exit 1
    fi
    mv -f -- "$tmpfile" "$directory/gradle.properties"
done

echo 'Provisioned Gradle homes: .gradle (retained), .gradle-reader, .gradle-responder'

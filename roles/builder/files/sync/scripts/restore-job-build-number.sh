#!/usr/bin/env bash
# Process jobs/<job>/<branch>/job.json. Never move Jenkins build numbers backwards.
# A branch may publish multiple artifacts/images; process each recovery source.
set -euo pipefail
[[ $# -eq 2 ]] || { echo 'usage: restore-job-build-number.sh JOB_JSON SSH_ALIAS' >&2; exit 2; }
metadata="$1"; host="$2"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ -f "$metadata" ]] || { echo "ERROR: missing $metadata" >&2; exit 2; }
command -v python3 >/dev/null || { echo 'ERROR: python3 required' >&2; exit 2; }
command -v ssh >/dev/null || { echo 'ERROR: ssh required' >&2; exit 2; }

# Validate every source before making any changes to Jenkins. Output one TSV
# record per artifact/image. Reject control characters and unsafe Groovy inputs.
records="$(python3 - "$metadata" <<'PYCODE'
import json, re, sys
try:
    with open(sys.argv[1], encoding='utf-8') as fp:
        x = json.load(fp)
    full = x['jenkins']['jobFullName']
    assert isinstance(full, str) and re.fullmatch(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+', full), 'invalid Jenkins branch full name'
    images = x.get('dockerImages', [])
    artifacts = x.get('artifacts', [])
    assert isinstance(images, list) and isinstance(artifacts, list), 'recovery source fields must be arrays'
    assert len(images) + len(artifacts) >= 1, 'no dockerImages or artifacts entries'
    for source in images:
        image = source['image']
        assert isinstance(image, str) and re.fullmatch(r'[a-z0-9_.-]+(?:/[a-z0-9_.-]+)+', image), 'invalid Docker image'
        print('\t'.join((full, 'docker', image)))
    for a in artifacts:
        group, artifact, repo = (a[k] for k in ('groupId', 'artifactId', 'repositoryUrl'))
        assert isinstance(group, str) and re.fullmatch(r'[A-Za-z0-9_.-]+', group), 'invalid Maven groupId'
        assert isinstance(artifact, str) and re.fullmatch(r'[A-Za-z0-9_.-]+', artifact), 'invalid Maven artifactId'
        assert isinstance(repo, str) and re.fullmatch(r'https?://[A-Za-z0-9._:/-]+', repo), 'invalid Maven repositoryUrl'
        print('\t'.join((full, 'maven', group, artifact, repo)))
except (OSError, KeyError, AssertionError, ValueError, TypeError) as exc:
    print(f'ERROR: invalid job.json: {exc}', file=sys.stderr)
    sys.exit(2)
PYCODE
)" || { echo "ERROR: metadata validation failed: $metadata" >&2; exit 2; }
[[ -n "$records" ]] || { echo "ERROR: empty recovery metadata: $metadata" >&2; exit 2; }

while IFS=$'\t' read -r job kind field1 field2 field3; do
    if [[ "$kind" == maven ]]; then
        export JOB_FULL_NAME="$job" DEP_GROUP="$field1" DEP_ARTIFACT="$field2" \
            ARCHIVA_REPO_URL="$field3" JENKINS_CLI_SSH_HOST="$host" SCRIPT_DIR
        bash "$SCRIPT_DIR/update-next-jenkins-BuildNumber.sh"
    elif [[ "$kind" == docker ]]; then
        if published_build="$(python3 "$SCRIPT_DIR/latest-docker-build-number.py" "$field1")"; then
            :
        else
            rc=$?
            if [[ "$rc" -eq 1 ]]; then
                echo "NO PUBLISHED ARTIFACTS: $field1; leaving Jenkins $job nextBuildNumber unchanged" >&2
                continue
            fi
            echo "ERROR: Docker build-number lookup failed (rc=$rc): $field1" >&2
            exit 2
        fi
        [[ "$published_build" =~ ^[0-9]+$ ]] || { echo "ERROR: invalid build number: $published_build" >&2; exit 2; }
        ssh -o BatchMode=yes "$host" groovy = <<GROOVY
import jenkins.model.Jenkins
def item = Jenkins.get().getItemByFullName('${job}')
if (item == null) { throw new IllegalStateException('Missing Jenkins branch: ${job}') }
def oldNext = item.getNextBuildNumber()
def target = Math.max(oldNext, ${published_build} + 1)
if (target > oldNext) { item.updateNextBuildNumber(target); item.save() }
println "PASS ${job}: published=${published_build} oldNext=\${oldNext} next=\${item.getNextBuildNumber()}"
GROOVY
    else
        echo "ERROR: unsupported recovery kind $kind" >&2
        exit 2
    fi
done <<< "$records"

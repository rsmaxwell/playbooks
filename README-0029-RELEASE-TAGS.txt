0029-FEAT Playbooks release candidate (2026-11-26)

Apply with Beyond Compare to /home/richard/ansible-controller/playbooks on mango.
The only changed source file is roles/diaries/defaults/main.yaml, with three updated Docker image tags.
The MQTT ACL from the supplied 2026-11-26 13:11 source bundle already grants diaries/years/# to client, responder and reader; no ACL change is included here.
IMPORTANT: Production inventory may override role defaults. Check effective inventory settings before deployment.
Do not apply diaries.yaml until the production recovery check, backups, migration plan and explicit cutover approval are accepted.
Old release tags for rollback: client 0.0.9-build-80; responder 0.0.9-build-86; web 0.0.9-build-9.

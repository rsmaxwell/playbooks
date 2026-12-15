#!/bin/bash

cd ~/projects/builder

# 
# make sure the 'kind' cluster exists
#
found=false
# "kind get clusters" also lists a cluster whose node container is stopped.
if kind get clusters 2>/dev/null | grep -qx kind; then
    echo "the 'kind' cluster already exists"
    found=true
fi

if [ "${found}" = false ]; then
    kind create cluster --config files/cluster.yaml
    result=$?
    if [ ! ${result} -eq 0 ]; then
        echo "Error: $0[${LINENO}]"
        echo "'kind create cluster' failed"
        exit 2
    fi

    echo "changed"
    exit 1
fi

echo "ok"

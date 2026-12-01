#!/usr/bin/env python3
"""Return largest Docker Hub *-build-N tag for a public image, or fail closed."""
import json
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

MAX_PAGES = 100
TAG_RE = re.compile(r'^.+-build-([0-9]+)$')
IMAGE_RE = re.compile(r'^[a-z0-9][a-z0-9_.-]*/[a-z0-9][a-z0-9_.-]*$')


def latest_build(image, opener=urllib.request.urlopen):
    if not IMAGE_RE.fullmatch(image):
        raise ValueError('expected Docker Hub namespace/image')
    namespace, repository = image.split('/')
    base = f'https://hub.docker.com/v2/repositories/{namespace}/{repository}/tags'
    url = base + '?page_size=100'
    highest = None
    for _ in range(MAX_PAGES):
        with opener(urllib.request.Request(url, headers={'Accept': 'application/json'}), timeout=20) as response:
            document = json.load(response)
        for entry in document.get('results', []):
            match = TAG_RE.fullmatch(entry.get('name', ''))
            if match:
                number = int(match.group(1))
                highest = number if highest is None else max(highest, number)
        next_url = document.get('next')
        if not next_url:
            if highest is None:
                return None
            return highest
        parsed = urllib.parse.urlparse(next_url)
        if parsed.scheme != 'https' or parsed.hostname != 'hub.docker.com' or parsed.path != urllib.parse.urlparse(base).path:
            raise ValueError('unexpected Docker Hub pagination URL')
        url = next_url
    raise ValueError(f'exceeded {MAX_PAGES} Docker Hub tag pages; refusing partial maximum')


if __name__ == '__main__':
    try:
        if len(sys.argv) != 2:
            raise ValueError('usage: latest-docker-build-number.py namespace/image')
        result = latest_build(sys.argv[1])
        if result is None:
            print(f'NO PUBLISHED ARTIFACTS: {sys.argv[1]} has no matching *-build-N tags', file=sys.stderr)
            sys.exit(1)
        print(result)
    except (ValueError, KeyError, TypeError, urllib.error.URLError, TimeoutError) as exc:
        print(f'ERROR: Docker Hub lookup failed: {exc}', file=sys.stderr)
        sys.exit(2)

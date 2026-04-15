# registry-v2-scrub

Safely delete Docker Registry images with proper shared blob handling.

## The Problem

Registry v2.x only supports deletion by digest — not by tag. And it performs **no reference checking**. Multiple tags often share the same manifest (retagging, promoting). Delete that digest → all tags break:

```
Before:  myapp:v1 ──→ sha256:abc123 ←── myapp:v2
API DELETE .../manifests/sha256:abc123
After:   myapp:v1 ──→ (gone)        ←── myapp:v2 ← BOTH BROKEN
```

Same with layers: images share base layers. Delete blindly → corrupt other images.

This is a **global knowledge problem**: safe deletion needs ALL references. The API operates locally and blindly.

Registry v3.x added tag-only deletion (`DELETE .../manifests/v1`), but blobs still need GC — which is stop-the-world, all-or-nothing, and slow.

## When This Tool Helps

For Registry 3.x single tag deletes, just use the API. This tool is overkill.

Use this if:
- **Registry 2.x** — API deletes by digest, breaks shared tags
- **Batch + cleanup** — one scan beats N API calls + full GC
- **Diagnostics** — `--check` finds corruption, `--gc` shows orphans

## Usage

**Stop the registry first:**
```bash
registry-v2-scrub myapp:v1.0          # delete tag
registry-v2-scrub myapp               # delete repo
cat images.txt | registry-v2-scrub -b # batch delete
registry-v2-scrub --check             # health check
registry-v2-scrub --gc                # garbage collect
registry-v2-scrub -n myapp:v1.0       # dry run
```

## Options

| Option | Description |
|--------|-------------|
| `-n, --dry-run` | Show what would be deleted |
| `-v, --verbose` | Detailed progress |
| `-b, --batch` | Read images from stdin |
| `-g, --gc` | Garbage collect orphaned data |
| `-c, --check` | Find dangling blobs (wasted space) and missing blobs (corruption) |
| `--save-refs FILE` | Save reference graph |
| `--load-refs FILE` | Load cached reference graph |
| `REGISTRY_DATA_DIR` | Registry root (default: `/var/lib/registry/docker/registry/v2`) |
| `TMPDIR` | Scratch space for refs.txt (default: `/dev/shm`) |

## How It Works

Builds a reference graph (refs.txt) once, then queries it for deletions:

1. Scan registry → all blob references
2. For each deletion → check what's safe to remove
3. Delete only blobs where ALL references are to deleted items

O(N + M) instead of O(N × M). Batch delete from large registries in minutes.

## Requirements

- Bash 4+, gawk, jq
- Registry stopped

## See Also

- [docker-registry#988](https://github.com/docker-archive/docker-registry/issues/988) — the original issue
- [delete-docker-registry-image](https://github.com/burnettk/delete-docker-registry-image) — similar tool


# shellcheck shell=bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# What an image build removes once it has succeeded, sourced by the image
# scripts of tool/:
#
#   . "$(dirname "$0")/image_cleanup.sh"
#
# Every removal names the image: never `docker image prune` or
# `docker system prune`, which also take images pulled by digest. A plain
# `docker rmi` (no -f) refuses an image a container uses, and that refusal is
# kept: the image stays.
#
#   tsm_image_id <reference>
#       The image id the reference names now; empty when there is none.
#
#   tsm_drop_replaced <old id> <reference>
#       After a rebuild of <reference> under the same tag: removes the image
#       the tag named before (<old id>, from tsm_image_id before the build),
#       once nothing names it any more. Nothing when the build gave the same
#       image or there was none.
#
#   tsm_drop_other_tags <repository> <kept tag>...
#       Removes every <repository>:<tag> on this machine except the kept tags
#       (and `latest`): the earlier versions a new version replaces.

tsm_image_id() {
  docker image inspect -f '{{.Id}}' "$1" 2>/dev/null || true
}

tsm_drop_replaced() {
  local old="$1" ref="$2" new
  [ -n "$old" ] || return 0
  new="$(tsm_image_id "$ref")"
  [ "$old" = "$new" ] && return 0
  # Still tagged under another name: that name keeps it.
  [ -z "$(docker image inspect -f '{{join .RepoTags " "}}' "$old" 2>/dev/null)" ] || return 0
  docker rmi "$old" >/dev/null 2>&1 && echo "removed the image $ref replaced (${old:7:12})"
  return 0
}

tsm_drop_other_tags() {
  local repository="$1" tag kept keep
  shift
  docker image ls "$repository" --format '{{.Tag}}' 2>/dev/null | while read -r tag; do
    keep=0
    [ "$tag" = "<none>" ] || [ "$tag" = latest ] && keep=1
    for kept in "$@"; do [ "$tag" = "$kept" ] && keep=1; done
    [ "$keep" = 1 ] && continue
    docker rmi "$repository:$tag" >/dev/null 2>&1 && echo "removed $repository:$tag (replaced)"
  done
  return 0
}

# Builds an update script for packages that download a prebuilt GitHub release
# asset per platform. nix-update only updates the hash for the current system,
# so these packages keep their version and per-system hashes in a JSON file
# that this script rewrites.
{
  lib,
  writeShellApplication,
  curl,
  jq,
}:
{
  owner,
  repo,
  # Path of the JSON file, relative to the repository root.
  sourcesFile,
  # Attribute set of system to download URL. "@version@" is replaced by the
  # release version.
  urls,
  tagPrefix ? "v",
}:
lib.getExe (writeShellApplication {
  name = "update-${repo}";
  # Uses the nix from PATH, so prefetched files land in the caller's store.
  runtimeInputs = [
    curl
    jq
  ];
  text = ''
    sources_file=${lib.escapeShellArg sourcesFile}
    current_version=$(jq --raw-output .version "$sources_file")

    curl_arguments=(--fail --silent --show-error --location)
    if [[ -n "''${GITHUB_TOKEN:-}" ]]; then
      curl_arguments+=(--header "Authorization: Bearer $GITHUB_TOKEN")
    fi

    latest_version=$(
      curl "''${curl_arguments[@]}" \
        "https://api.github.com/repos/${owner}/${repo}/releases?per_page=100" |
        jq --raw-output --arg prefix ${lib.escapeShellArg tagPrefix} '
          [.[] | select((.draft or .prerelease) | not) | .tag_name
            | select(startswith($prefix)) | ltrimstr($prefix)]
          | first // empty'
    )
    if [[ -z "$latest_version" ]]; then
      echo "No release of ${owner}/${repo} with tag prefix '${tagPrefix}' found" >&2
      exit 1
    fi
    if [[ "$latest_version" == "$current_version" ]]; then
      echo "${repo} is already at $current_version"
      exit 0
    fi

    hashes='{}'
    while read -r system url_template; do
      url=''${url_template//@version@/$latest_version}
      hash=$(nix store prefetch-file --json --hash-type sha256 "$url" | jq --raw-output .hash)
      hashes=$(jq --arg system "$system" --arg hash "$hash" '.[$system] = $hash' <<<"$hashes")
    done < <(jq --raw-output 'to_entries[] | "\(.key) \(.value)"' <<<${lib.escapeShellArg (builtins.toJSON urls)})

    jq --null-input --arg version "$latest_version" --argjson hashes "$hashes" \
      '{version: $version, hashes: $hashes}' >"$sources_file"
    echo "Updated ${repo} from $current_version to $latest_version"
  '';
})

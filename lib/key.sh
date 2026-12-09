#!/usr/bin/env bash
# The gateway's consumer keys, issued on the architect's laptop beside the consumers' checkouts:
# the issue that generates a consumer's key, writes it into the consumer repository's own
# age-encrypted fnox.toml through fnox, and writes only its SHA-256 hash, class, and aliases into
# the key list, compose/torii/keys.toml; the revoke that deletes a consumer's entry from the key
# list; and the list of the consumers holding one. The key list is the gateway's one record of
# issued keys, validated as the render validates it (hosting_gateway_keys in lib/gateway.sh), and
# no key is printed, put on a command line, or written to disk unencrypted. Sourced by
# lib/hosting.sh. See docs/gateway.md.

# Refuses a consumer name that isn't lowercase letters, digits, and hyphens, starting with a
# letter or digit, the form the key list holds.
hosting_key_consumer() {
  if [[ ! $1 =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
    echo "hosting: consumer '$1' is not lowercase letters, digits, and hyphens" >&2
    return 1
  fi
}

# Refuses a class the template given, decoded to JSON (hosting_gateway_template), defines no key
# for: hosting_key_class <class> <template>.
hosting_key_class() {
  local classes
  classes=$(hosting_gateway_jq 'key_classes | join(" ")' -r <<<"$2") || return
  if [[ " $classes " != *" $1 "* ]]; then
    echo "hosting: class '$1' is none of $classes" >&2
    return 1
  fi
}

# Refuses a variable name that isn't an environment variable's: letters, digits, and underscores,
# not starting with a digit.
hosting_key_variable() {
  if [[ ! $1 =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    echo "hosting: variable '$1' is not letters, digits, and underscores, not starting with a" \
      "digit" >&2
    return 1
  fi
}

# Prints the comma-separated aliases given as a JSON list, after refusing, as the render does, one
# the template given, decoded to JSON (hosting_gateway_template), doesn't route:
# hosting_key_aliases <aliases> <template>.
hosting_key_aliases() {
  local aliases
  aliases=$(jq -nc --arg aliases "$1" '$aliases | split(",")') || return
  # shellcheck disable=SC2016 # $template is jq's, bound by --argjson.
  hosting_gateway_report "key issue" "$aliases" \
    'alias_list_errors($template | routed_aliases; ["aliases"])' \
    --argjson template "$2" || return
  echo "$aliases"
}

# Prints the name of the one age provider of the fnox config at the path given, a consumer
# repository's fnox.toml, after refusing a path holding no file, a file that doesn't decode as
# TOML, and a config whose age providers aren't exactly one, since the key is encrypted to that
# provider's recipients.
hosting_key_provider() {
  local config providers
  if [[ ! -f $1 ]]; then
    echo "hosting: $1 is missing; a consumer repository commits its fnox.toml at its root" >&2
    return 1
  fi
  config=$(hosting_gateway_toml "$1" "$1") || return
  providers=$(jq -r '(.providers // {}) | objects | to_entries[]
    | select(.value | objects | .type == "age") | .key' <<<"$config") || return
  if [[ -z $providers || $providers == *$'\n'* ]]; then
    echo "hosting: $1 is no fnox config with exactly one age provider, which the key is" \
      "encrypted to" >&2
    return 1
  fi
  echo "$providers"
}

# Succeeds when the fnox config at the path given holds the variable given:
# hosting_key_held <path> <variable>.
hosting_key_held() {
  hosting_yq -p toml -o json '.' "$1" |
    jq -e --arg variable "$2" '.secrets // {} | has($variable)' >/dev/null
}

# Prints the description of the variable given in the fnox config at the path given, or nothing
# when it has none: hosting_key_description <path> <variable>.
hosting_key_description() {
  hosting_yq -p toml -o json '.' "$1" |
    jq -r --arg variable "$2" '.secrets[$variable].description? // empty | strings'
}

# Prints a new key: 32 bytes from /dev/urandom as 64 lowercase hex digits, the spike's format.
hosting_key_generate() {
  od -A n -v -t x1 -N 32 /dev/urandom | tr -d ' \n'
}

# Prints the SHA-256 hash of the key given as lowercase hex, agentgateway's hash of a presented
# key: of its exact characters, no newline. The key reaches no command's arguments.
hosting_key_hash() {
  printf %s "$1" | sha256sum | cut -d ' ' -f 1
}

# Writes the key list given, the key list's JSON, to compose/torii/keys.toml in place of
# the old one, keeping the old one's leading comment lines, once a copy validates against the
# template given (hosting_gateway_keys). Fails, removing the copy and leaving the key list as it
# was, when the copy is invalid: hosting_key_write <keys> <template>.
hosting_key_write() {
  local copy
  copy=$(mktemp "$HOSTING_GATEWAY/keys.toml.XXXXXX") || return
  chmod 644 "$copy"
  if {
    sed -n '/^#/!q; p' "$HOSTING_GATEWAY/keys.toml"
    jq -r '(.keys // [])[]
      | "\n[[keys]]\nconsumer = \"\(.consumer)\"\nclass = \"\(.class)\"",
        "aliases = [\(.aliases | map(tojson) | join(", "))]\nsha256 = \"\(.sha256)\""' <<<"$1"
  } >"$copy" && hosting_gateway_keys "$2" "$copy" >/dev/null; then
    mv "$copy" "$HOSTING_GATEWAY/keys.toml"
    return
  fi
  rm -f "$copy"
  return 1
}

# Issues the consumer given a key of the class given, for the comma-separated aliases given, or
# rotates the one it holds when none are, keeping its aliases: validates the consumer's name, the
# class, the variable's name, the aliases, the consumer repository's fnox.toml
# (hosting_key_provider), and the key list, refusing a new key for a consumer the list already
# holds or under a variable the fnox.toml already holds, and a rotate for a consumer the list
# doesn't hold or under a variable the fnox.toml doesn't hold; then generates the key
# (hosting_key_generate), writes it with fnox set, by stdin, into the repository's fnox.toml as the
# variable, encrypted to its age provider's recipients, and only then writes the key's hash, class,
# and aliases into the key list, on a rotate the hash and class alone, in the consumer's entry.
# Gives the variable a description when it has none; fnox keeps one it has. Commits nothing:
# hosting_key_issue <consumer> <class> <repository> <variable> [aliases].
hosting_key_issue() {
  local consumer=$1 class=$2 repository=$3 variable=$4 aliases=${5:-} template keys held fnox
  local provider description key hash options=()
  hosting_key_consumer "$consumer" || return
  template=$(hosting_gateway_template) || return
  hosting_key_class "$class" "$template" || return
  hosting_key_variable "$variable" || return
  if [[ -n $aliases ]]; then
    aliases=$(hosting_key_aliases "$aliases" "$template") || return
  fi
  if [[ ! -d $repository ]]; then
    echo "hosting: $repository is no directory; give the consumer repository's checkout" >&2
    return 1
  fi
  fnox=$(cd "$repository" && pwd)/fnox.toml
  provider=$(hosting_key_provider "$fnox") || return
  keys=$(hosting_gateway_keys "$template") || return
  held=$(jq --arg consumer "$consumer" '[(.keys // [])[] | select(.consumer == $consumer)]
    | length' <<<"$keys")
  if ((held > 0)) && [[ -n $aliases ]]; then
    echo "hosting: $consumer already holds a key; --rotate replaces it" >&2
    return 1
  fi
  if ((held == 0)) && [[ -z $aliases ]]; then
    echo "hosting: $consumer holds no key to rotate; issue one with --aliases" >&2
    return 1
  fi
  if [[ -n $aliases ]] && hosting_key_held "$fnox" "$variable"; then
    echo "hosting: $fnox already holds $variable, which a new key would overwrite; give a variable" \
      "it doesn't hold, or, if nothing uses that value, remove it first with fnox -c $fnox remove" \
      "$variable" >&2
    return 1
  fi
  if [[ -z $aliases ]] && ! hosting_key_held "$fnox" "$variable"; then
    echo "hosting: $fnox holds no $variable to rotate; give the variable it holds the key under" >&2
    return 1
  fi
  description=$(hosting_key_description "$fnox" "$variable") || return
  if [[ -z $description ]]; then
    description="The ai-hosting model gateway's API key for $consumer, which it presents to"
    description+=" the gateway on gb10-2 as a bearer token. The gateway's operator issues it with"
    description+=" \`hosting key issue\` in ai-hosting, which gives the gateway only its hash;"
    description+=" issue your own there for a gateway of your own."
    options=(--description "$description")
  fi
  key=$(hosting_key_generate) || return
  if [[ ! $key =~ ^[0-9a-f]{64}$ ]]; then
    echo "hosting: /dev/urandom gave no 32-byte key" >&2
    return 1
  fi
  hash=$(hosting_key_hash "$key") || return
  printf %s "$key" | fnox -c "$fnox" set --provider "$provider" "${options[@]}" \
    "$variable" >/dev/null || return
  keys=$(jq --arg consumer "$consumer" --arg class "$class" --arg sha256 "$hash" \
    --argjson aliases "${aliases:-null}" '
    (. // {}) | .keys = if $aliases == null
            then [.keys[] | if .consumer == $consumer then .class = $class | .sha256 = $sha256
                            else . end]
            else (.keys // []) + [{$consumer, $class, $aliases, $sha256}] end' \
    <<<"$keys") || return
  hosting_key_write "$keys" "$template"
}

# Revokes the consumer given's key: validates its name and the key list, refusing a consumer the
# list doesn't hold, then deletes its entry from the key list, which the gateway drops at the next
# hosting gateway render on gb10-2. Leaves the consumer's fnox.toml as it is, and commits nothing.
hosting_key_revoke() {
  local template keys
  hosting_key_consumer "$1" || return
  template=$(hosting_gateway_template) || return
  keys=$(hosting_gateway_keys "$template") || return
  if ! jq -e --arg consumer "$1" 'any((.keys // [])[]; .consumer == $consumer)' <<<"$keys" \
    >/dev/null; then
    echo "hosting: $1 holds no key" >&2
    return 1
  fi
  keys=$(jq --arg consumer "$1" '.keys |= map(select(.consumer != $consumer))' <<<"$keys") ||
    return
  hosting_key_write "$keys" "$template"
}

# Prints a table of the consumers the key list holds a hash for, each with its class and aliases, in
# the key list's order, or a line saying none does, after validating the key list.
hosting_key_list() {
  local keys
  keys=$(hosting_gateway_keys "$(hosting_gateway_template)") || return
  if jq -e '(.keys // []) | length == 0' <<<"$keys" >/dev/null; then
    echo "no consumer holds a key; hosting key issue issues one"
    return
  fi
  printf '%-36s %-12s %s\n' CONSUMER CLASS ALIASES
  jq -r '.keys[] | [.consumer, .class, (.aliases | join(","))] | @tsv' <<<"$keys" |
    while IFS=$'\t' read -r consumer class aliases; do
      printf '%-36s %-12s %s\n' "$consumer" "$class" "$aliases"
    done
}

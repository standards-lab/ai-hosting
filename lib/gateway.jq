# Torii's config render, a jq module over the config template decoded to JSON (yq -o json
# 'explode(.)'): the validators of the template's routes, the key list, and the overflow switches,
# and the render that fills the template with the rows, the keys, and the switches. Included by
# lib/gateway.sh. See docs/gateway.md.

include "profile";

# Whether the route is an alias's: its backend is an `ai` backend, whose first group is the alias's
# row, or its Azure deployment when it has no row (azure_first).
def alias_route: .backends[0].ai != null;

# Whether the route is an alias's whose first group is its Azure deployment, and which has no row of
# its own: the provider that group holds declares itself Azure's, with `providerOverride: azure`. A
# second group, when it has one, is another alias's row.
def azure_first:
  alias_route
  and .backends[0].ai.groups[0].providers[0].provider.custom.providerOverride == "azure";

# The aliases the template routes, which a key may list.
def routed_aliases: [.routes[] | select(alias_route) | .name];

# The aliases the route's backends serve, each once: an `ai` backend the route's own name, a host
# backend the alias its host names.
def backend_aliases:
  .name as $name | [.backends[]? | if .ai != null then $name else .host end] | unique;

# The errors of the template's routes: each route serves one alias, the one its authorization rule
# asks the key for; a host backend's alias has a row; and an alias whose first group is Azure has
# that group and at most one more, each of one provider: the first names its deployment as the
# model, and the second is the row behind it, which names another alias with a row as its host and
# its model.
def route_errors:
  routed_aliases as $aliases
  | [.routes[] | select(azure_first) | .name] as $rowless
  | ($aliases - $rowless) as $rowed
  | .routes[]
  | backend_aliases as $served
  | [.name // "a route with no name"] as $path
  | if ($served | length) != 1 or ($served - $aliases) != [] then
      problem($path; "a route's backends serve one alias, one of \($aliases | join(", "))")
    elif (alias_route | not) and ($served - $rowless) == [] then
      problem($path; "a host backend names an alias with a row, and \($served[0]) has none")
    elif azure_first then
      .backends[0].ai.groups as $groups
      | (if ($groups | length) > 2 or any($groups[]; .providers | length != 1) then
           problem($path; "an Azure-first alias has two groups at most, each of one provider")
         else empty end),
        (if $groups[0].providers[0].provider.custom.model | type != "string" or . == "" then
           problem($path; "an Azure-first alias names its deployment, the provider's model")
         else empty end),
        ($groups[1].providers[0]? // empty
         | if .hostOverride as $host | $rowed | index([$host]) | not then
             problem($path;
               "the row behind an Azure-first alias names its alias as its host, one of \($rowed | join(", "))")
           elif .provider.custom.model != .hostOverride then
             problem($path; "the row behind an Azure-first alias names its alias as its model")
           else empty end)
    else empty end;

# The key classes the template defines, one template key each.
def key_classes: [.gateways.consumer.apiKey.keys[].metadata.class];

# The aliases whose route has an Azure group behind its row's, each of which the overflow switches
# turn on or off.
def switchable:
  [.routes[] | select((azure_first | not) and (.backends[0].ai.groups | length > 1)) | .name];

# The errors of a key's alias list, at the path given, with the aliases the template routes: a list
# of one or more of them.
def alias_list_errors($aliases; $path):
  if type != "array" or length == 0 then
    problem($path; "required, a list of one or more of \($aliases | join(", "))")
  else
    to_entries[] | select(.value as $alias | $aliases | index([$alias]) | not)
    | problem($path + [.key]; "\(.value | tojson) is none of \($aliases | join(", "))")
  end;

# The errors of the key list (keys.toml decoded to JSON), with the classes and aliases given: each
# [[keys]] entry holds a consumer, lowercase letters, digits, and hyphens; a class the template
# defines; the aliases it may use, one or more of those the template routes; and its key's SHA-256
# hash as 64 lowercase hex digits; no consumer or hash is listed twice.
def key_errors($classes; $aliases):
  (. // {}) as $doc
  | ($doc | unknown_keys(["keys"]; [])),
    (($doc.keys // []) as $keys
     | if ($keys | type) != "array" then problem(["keys"]; "an array of tables, [[keys]]")
       else
         ($keys | to_entries[] | .key as $i | .value as $key | ["keys", $i] as $path
          | if ($key | type) != "object" then problem($path; "a table")
            else
              ($key | unknown_keys(["consumer", "class", "aliases", "sha256"]; $path)),
              (if ($key.consumer | type) != "string"
                  or ($key.consumer | test("^[a-z0-9][a-z0-9-]*$") | not) then
                 problem($path + ["consumer"]; "required, lowercase letters, digits, and hyphens")
               else empty end),
              (if $classes | index([$key.class]) | not then
                 problem($path + ["class"]; "required, one of \($classes | join(", "))")
               else empty end),
              ($key.aliases | alias_list_errors($aliases; $path + ["aliases"])),
              (if ($key.sha256 | type) != "string" or ($key.sha256 | test("^[0-9a-f]{64}$") | not)
               then problem($path + ["sha256"]; "required, 64 lowercase hex digits")
               else empty end)
            end),
         ([$keys[] | objects | .consumer | strings] | group_by(.)[] | select(length > 1)
          | problem(["keys"]; "consumer \(.[0]) is listed more than once")),
         ([$keys[] | objects | .sha256 | strings] | group_by(.)[] | select(length > 1)
          | problem(["keys"]; "a hash is listed more than once"))
       end);

# The errors of the overflow switches (overflow.toml decoded to JSON), with the aliases given:
# exactly one switch an alias, each true or false.
def overflow_errors($aliases):
  (. // {}) as $doc
  | ($doc | keys_unsorted[] as $key | select($aliases | index([$key]) | not) | $key
     | problem([.];
         "no alias with an Azure group behind its row; the switches are \($aliases | join(", "))")),
    ($aliases[] as $alias
     | if ($doc | has($alias) | not) then problem([$alias]; "required, true or false")
       elif ($doc[$alias] | type) != "boolean" then problem([$alias]; "true or false")
       else empty end);

# The errors of the rows (each class profile's rows, as {alias, port, model}) for the template's
# alias routes: each route's alias is one row's, or no row's when the route is azure_first, whose
# row behind, when it has one, is a row's.
def row_errors($rows):
  .routes[] | select(alias_route) | .name as $alias
  | [$rows[] | select(.alias == $alias)] as $matches
  | if azure_first then
      (if ($matches | length) > 0 then
         problem([$alias];
           "a class profile has a row with this alias, which the template routes to Azure first")
       else empty end),
      (.backends[0].ai.groups[1].providers[0].hostOverride? // empty
       | select(. as $behind | [$rows[] | select(.alias == $behind)] == [])
       | problem([$alias]; "no class profile has a row with \(.), the row behind it"))
    elif ($matches | length) == 0 then problem([$alias]; "no class profile has a row with this alias")
    elif ($matches | length) > 1 then problem([$alias]; "more than one class profile has this alias")
    else empty end;

# The rendered config: the template, each alias route's row provider at its host and its row's
# port, its /v1/models answer listing the alias with its row's model as root, and its Azure group
# dropped when the alias's switch is off; an alias whose first group is Azure, its Azure provider as
# the template has it, its deployment as root, and the row behind it at that row's host and port;
# each host backend that names an alias, at that alias's row host and port; each route's
# authorization rule, which refuses a key that doesn't list the route's alias; and one key a
# [[keys]] entry, its class's template key with the entry's hash, consumer, and aliases.
def render($rows; $keys; $overflow):
  .gateways.consumer.apiKey.keys as $templates
  | .gateways.consumer.apiKey.keys = [
      ($keys // {}).keys // [] | .[] as $key
      | $templates[] | select(.metadata.class == $key.class)
      | .keyHash = "sha256:\($key.sha256)" | .metadata.name = $key.consumer
      | .metadata.aliases = $key.aliases
    ]
  | .routes |= map(
      .policies.authorization.rules
        += [{require: "\(backend_aliases[0] | tojson) in apiKey.aliases"}])
  | .routes |= map(
      if alias_route then
        .name as $alias
        | (if azure_first then {model: .backends[0].ai.groups[0].providers[0].provider.custom.model}
           else $rows[] | select(.alias == $alias) end) as $served
        | (.policies.directResponse.conditional[]
           | select(.condition == "request.path == \"/v1/models\"") | .body)
          = ({object: "list",
              data: [{id: $alias, object: "model", owned_by: "gateway", root: $served.model}]}
             | tojson)
        | if azure_first then .
          else .backends[0].ai.groups[0].providers[0].hostOverride += ":\($served.port)" end
        | if ($overflow // {})[$alias] == false then .backends[0].ai.groups |= .[:1] else . end
      else . end)
  | ([.routes[] | select(alias_route and (azure_first | not))
      | {key: .name, value: .backends[0].ai.groups[0].providers[0].hostOverride}]
     | from_entries) as $hosts
  | .routes[].backends[] |= if has("host") then .host = $hosts[.host] else . end
  | (.routes[] | select(azure_first) | .backends[0].ai.groups[1:][].providers[].hostOverride)
    |= $hosts[.];

# The smoke's minimal request for each alias the rendered config routes, in its order, as
# {alias, path, body}: an embedding of "ping" for the embedding alias, and a chat completion of
# "ping" for any other, bounded at 1 output token, or 16 for an alias whose first group is Azure.
# See docs/gateway.md, "Operating the stack on gb10-2".
def smoke_requests:
  [.routes[] | select(alias_route) | .name as $alias
   | if $alias == "embedding" then
       {alias: $alias, path: "/\($alias)/v1/embeddings", body: {model: $alias, input: "ping"}}
     else
       {alias: $alias, path: "/\($alias)/v1/chat/completions",
        body: {model: $alias, messages: [{role: "user", content: "ping"}],
               max_tokens: (if azure_first then 16 else 1 end)}}
     end];

# The consumer and aliases of the rendered config's key whose SHA-256 is the hash given, as
# {consumer, aliases}, or nothing when it holds no such key.
def hashed_key($hash):
  first(.gateways.consumer.apiKey.keys[] | select(.keyHash == "sha256:\($hash)")
        | {consumer: .metadata.name, aliases: .metadata.aliases});

# Applies to $source the edits the patch list holds for $target. Each anchor
# must occur exactly once, so a changed upstream file fails instead of being
# half patched. {{title}} in a replacement stands for the application's title.
#
#   jq -j --arg target NAME --arg title NAME --rawfile source FILE -f brand-patch.jq brand-patches.json
.[]
| select(.target == $target)
| reduce .edits[] as [$from, $to] ($source;
    split($from) as $parts
    | if ($parts | length) == 2 then $parts | join($to | split("{{title}}") | join($title))
      else error("anchor not found exactly once: \($from)")
      end)

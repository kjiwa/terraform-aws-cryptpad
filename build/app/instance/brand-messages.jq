# Inserts into the translation override ($source) a line for each of CryptPad's
# English strings that names CryptDrive, or that names CryptPad in a key below.
# The lines go first, so the override's own strings win.
#
#   jq -j --arg title NAME --rawfile source FILE -f brand-messages.jq messages.json
def titled: [
  "anonymousStoreDisabled", "broadcast_maintenance", "disabledApp", "driveOfflineError",
  "error_embeddingDisabled", "errorPopupBlocked", "fm_burnThisDrive", "fm_burnThisDriveButton",
  "header_homeTitle", "help_genericMore", "label_logo", "mfa_recovery_hint", "newVersionError",
  "register_warning_note", "resources_imageBlocked", "settings_cacheHint",
  "settings_changePasswordError", "settings_colorthemeHint", "settings_deleteModal",
  "settings_safeLinksHint", "share_contactPasswordAlert", "share_noContactsLoggedIn",
  "ssoauth_form_hint_login", "ssoauth_form_hint_register", "ssoauth_header",
  "ui_openDirectly", "user_about"
];

def renamed($key):
  gsub("CryptDrive"; "Drive")
  | if $key | IN(titled[]) then
      gsub("(?<this>[Tt]his) CryptPad( instance)?"; "\(.this) server") | gsub("CryptPad"; $title)
    else . end;

[ paths(strings) as $path
  | getpath($path) as $old
  | ($old | renamed($path[0] | tostring)) as $new
  | select($new != $old)
  | "    Messages" + ([$path[] | "[" + @json + "]"] | add) + " = " + ($new | @json) + ";\n"
] as $lines
| "function (Messages) {\n" as $anchor
| ($source | split($anchor)) as $parts
| if ($parts | length) == 2 then $parts[0] + $anchor + ($lines | add // "") + $parts[1]
  else error("anchor not found exactly once: \($anchor)")
  end

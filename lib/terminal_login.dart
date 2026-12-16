import 'dart:convert';

/// SSH authentication notices are text, not instructions for the terminal.
String loginNotice(String text) => text
    .replaceAll('\r\n', '\n')
    .replaceAll('\r', '\n')
    .replaceAll(RegExp(r'[\x00-\x08\x0b-\x1f\x7f-\x9f]'), '')
    .trimRight();

// Snapshot the last recorded login before the attach PTY can update it.
// Don't run update-motd scripts or modify the user's startup files.
const _previousLogin = r'''
previous=
if [ ! -e "$HOME/.hushlogin" ]; then
  for tool in lastlog lastlog2; do
    command -v "$tool" >/dev/null 2>&1 || continue
    previous=$(LC_ALL=C "$tool" -u "$(id -un)" 2>/dev/null |
      awk 'NR == 2 && !/Never logged in/ && /[0-9]:[0-9]/ {
        $1=""; sub(/^ +/,""); print; exit
      }')
    [ -z "$previous" ] || break
  done
fi
''';

// Run once inside the new pane. Waiting for the first attach keeps long
// welcomes in the local scrollback instead of losing their first rows.
const _welcome = r'''
tmux wait-for serverbox-ready 2>/dev/null
if [ -n "$1" ]; then
  printf "%s" "$1" | base64 -d 2>/dev/null
  printf "\n"
fi
if [ ! -e "$HOME/.hushlogin" ]; then
  for file in /run/motd.dynamic /etc/motd; do
    if [ -f "$file" ] && [ -r "$file" ] && [ -s "$file" ]; then
      head -c 65536 "$file" 2>/dev/null
      printf "\n"
    fi
  done
  if [ -n "$2" ]; then printf "Last login: %s\n" "$2"; fi
fi
exec "$SHELL" -l
''';

String newPaneCommand(String tmux, int width, int height, String banner) {
  // No server-provided text is evaluated as shell code.
  final notice = base64Encode(utf8.encode(loginNotice(banner)));
  final create = '$tmux new-session -d -s terminal -x $width -y $height';
  return '''
$_previousLogin
$create /bin/sh -c '$_welcome' serverbox '$notice' "\$previous" ''';
}

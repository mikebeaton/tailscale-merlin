# Shared by the installer and uninstaller. Never follow another add-on's symlink.
hooks='services-start post-mount unmount services-stop service-event-end'
hook_line() {
    printf '%s hook %s "$@" || : # tailscale-merlin\n' "$service" "$1"
}

# Check every hook before changing any. Keep a snapshot for the final check:
# installation can spend some time waiting for a drive selection or download.
prepare_hooks() {
    for name in $hooks; do
        path=$scripts/$name
        if [ -L "$path" ]; then
            [ "$(readlink "$path")" = tailscale-merlin ] || fail "Unrecognised hook link: $path"
            touch "$tmp/$name.link"
        elif [ -e "$path" ]; then
            [ -f "$path" ] && [ -x "$path" ] && head -n 1 "$path" | grep -Eq '^#!/bin/(a)?sh([[:blank:]]|$)' &&
                /bin/sh -n "$path" || fail "Expected an executable shell script: $path"
            cp -p "$path" "$tmp/$name.old"
            # A one-line shebang without a newline cannot take another line.
            [ "$(wc -l < "$path")" -gt 0 ] || fail "Missing newline after #! in $path"
            line=$(hook_line "$name")
            if grep -Fq "$service" "$path"; then
                [ "$(grep -F "$service" "$path")" = "$line" ] || fail "Check existing tailscale-merlin commands in $path"
            fi
        fi
    done
}

# Insert before any early exit. A separate process keeps the hook's arguments,
# variables and error handling independent of the service's own shell settings.
apply_hooks() {
    for name in $hooks; do
        path=$scripts/$name
        old=$tmp/$name.old
        new=$tmp/$name.new
        line=$(hook_line "$name")
        if [ -f "$old" ]; then
            [ ! -L "$path" ] && cmp -s "$old" "$path" || fail "Hook changed: $path"
            if [ "$1" = install ]; then
                if grep -Fxq "$line" "$old"; then continue; fi
                { head -n 1 "$old"; echo "$line"; tail -n +2 "$old"; } > "$new"
            else
                if ! grep -Fxq "$line" "$old"; then continue; fi
                # Remove only a file we created and nobody else has used.
                printf '#!/bin/sh\n# Created by tailscale-merlin\n%s\n' "$line" > "$new"
                if cmp -s "$old" "$new"; then rm "$path"; continue; fi
                # Filter literal lines, not commands belonging to other scripts.
                awk -v line="$line" '$0 != line && $0 != "# Created by tailscale-merlin"' "$old" > "$new"
            fi
        else
            if [ -f "$tmp/$name.link" ]; then
                [ "$(readlink "$path")" = tailscale-merlin ] || fail "Hook changed: $path"
                if [ "$1" = remove ]; then rm "$path"; continue; fi
            else
                [ ! -e "$path" ] && [ ! -L "$path" ] || fail "Hook changed: $path"
                if [ "$1" = remove ]; then continue; fi
            fi
            printf '#!/bin/sh\n# Created by tailscale-merlin\n%s\n' "$line" > "$new"
        fi
        /bin/sh -n "$new" || fail "Invalid hook: $path"
        # Replace atomically on JFFS, preserving existing permissions and owner.
        staged=$scripts/.tailscale-merlin-$$
        (set -C; : > "$staged")
        if [ -f "$old" ]; then cp -p "$old" "$staged"; else chmod 755 "$staged"; fi
        cat "$new" > "$staged"
        mv -f "$staged" "$path"
    done
}

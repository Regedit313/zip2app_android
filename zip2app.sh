#!/data/data/com.termux/files/usr/bin/bash

if [ ! -d "$HOME/storage/shared" ]; then
    echo "Setting up storage..."
    termux-setup-storage
fi

ROOT_DIR="$HOME/storage/shared"
ROOT_SCRIPT="$ROOT_DIR/zip2app.sh"
APP_DIR="$ROOT_DIR/zip2app_android"
APP_SCRIPT="$APP_DIR/zip2app.sh"
SHORTCUT_SCRIPT="$APP_DIR/zip2app_termuxshortcut.sh"

DEFAULT_GITHUB_USER="Regedit313"
CONFIG="$APP_DIR/zip2app.conf"

CURRENT_SCRIPT="$(realpath "$0")"
ROOT_SCRIPT_REAL="$(realpath "$ROOT_SCRIPT" 2>/dev/null)"
APP_SCRIPT_REAL="$(realpath "$APP_SCRIPT" 2>/dev/null)"

mkdir -p "$APP_DIR"
mkdir -p "$APP_DIR/zip_files"
mkdir -p "$APP_DIR/zip_downloaded"

if [ "$CURRENT_SCRIPT" != "$ROOT_SCRIPT_REAL" ]; then
    cp "$CURRENT_SCRIPT" "$ROOT_SCRIPT"
fi

if [ "$CURRENT_SCRIPT" != "$APP_SCRIPT_REAL" ]; then
    cp "$CURRENT_SCRIPT" "$APP_SCRIPT"
fi

chmod +x "$ROOT_SCRIPT"
chmod +x "$APP_SCRIPT"

find "$APP_DIR" -mindepth 1 -maxdepth 1 \
    ! -name zip_files \
    ! -name zip_downloaded \
    ! -name zip2app.sh \
    ! -name zip2app.conf \
    -exec rm -rf {} +

find "$APP_DIR/zip_files" -mindepth 1 ! -iname "*.zip" -exec rm -rf {} +

cat > "$SHORTCUT_SCRIPT" << 'EOF'
#!/data/data/com.termux/files/usr/bin/bash

bash ~/storage/shared/zip2app_android/zip2app.sh
EOF

chmod +x "$SHORTCUT_SCRIPT"

cd "$APP_DIR" || exit 1

update_shortcuts() {
    mkdir -p ~/.shortcuts

    rm -f ~/.shortcuts/*_android.sh

    find ~/storage/shared/*_android/ -type f -name "*_termuxshortcut.sh" | while read -r file; do
        project="$(basename "$(dirname "$file")")"
        name="$project.sh"

        cp "$file" ~/.shortcuts/"$name"
        chmod +x ~/.shortcuts/"$name"

        echo "Installed shortcut: $name"
    done
}

valid_user() {
    [[ "$1" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,37}[a-zA-Z0-9])?$ ]]
}

github_user() {
    local user=""
    if [ -r "$CONFIG" ]; then
        user="$(cat "$CONFIG")"
    fi
    if valid_user "$user"; then
        echo "$user"
    else
        echo "$DEFAULT_GITHUB_USER"
    fi
}

download_ready() {
    command -v curl >/dev/null 2>&1 || return 1
    command -v jq >/dev/null 2>&1
}

app_installed() {
    [ -d "$ROOT_DIR/$1" ]
}

load_repositories() {
    local user="$1" filter="$2" page=1 response rows count repo branch
    clear
    echo "Loading GitHub repositories..."
    while true; do
        if ! response=$(curl -fsSL --connect-timeout 15 --max-time 60 "https://api.github.com/users/$user/repos?per_page=100&page=$page&type=owner&sort=full_name&direction=asc"); then
            echo "Cannot access GitHub."
            return 1
        fi
        if ! rows=$(printf '%s' "$response" | jq -r --arg mode "$filter" '.[] | select(.name | test("^[A-Za-z0-9_.-]+$")) | select($mode == "all" or ($mode == "apps" and (.name | endswith("_android"))) or ($mode == "other" and (.name | endswith("_android") | not))) | [.name,.default_branch] | @tsv'); then
            echo "Cannot read GitHub list."
            return 1
        fi
        while IFS=$'\t' read -r repo branch; do
            [ -n "$repo" ] || continue
            repos+=("$repo")
            branches+=("$branch")
        done <<< "$rows"
        count=$(printf '%s' "$response" | jq 'length')
        [ "$count" -eq 100 ] || break
        page=$((page+1))
    done
    return 0
}

download_archive() {
    local user="$1" repo="$2" branch="$3" url
    echo "Downloading $repo..."
    url="https://github.com/$user/$repo/archive/refs/heads/$(jq -rn --arg b "$branch" '$b|@uri').zip"
    work=$(mktemp -d "${TMPDIR:-$PREFIX/tmp}/zip2app.XXXXXX") || {
        echo "Cannot create temporary folder."
        return 1
    }
    if ! (cd "$work" || exit 1; curl -fL -OJ --connect-timeout 15 --max-time 600 "$url"); then
        echo "Download failed."
        rm -rf "$work"
        return 1
    fi
    local -a downloaded=("$work"/*.zip)
    archive="${downloaded[0]}"
    if [ "${#downloaded[@]}" -ne 1 ] || [ ! -f "$archive" ]; then
        echo "ZIP filename not received."
        rm -rf "$work"
        return 1
    fi
}

update_all_apps() {
    local user choice i repo work archive self_index="" updated=0 failed=0 self_download=""
    local -a repos=() branches=() selected=() failures=()
    clear
    if ! download_ready || ! command -v unzip >/dev/null 2>&1; then
        echo "Missing dependencies: curl / jq / unzip."
        echo "Please run Setup / Update (9)."
        read -p "Press Enter to continue..."
        return
    fi
    user=$(github_user)
    if ! load_repositories "$user" apps; then
        read -p "Press Enter to continue..."
        return
    fi
    clear
    echo "Update all apps"
    echo "GitHub: $user"
    echo
    for i in "${!repos[@]}"; do
        repo="${repos[i]}"
        app_installed "$repo" || continue
        if [ "$repo" = zip2app_android ]; then
            self_index="$i"
        else
            selected+=("$i")
        fi
    done
    if [ -n "$self_index" ]; then selected+=("$self_index"); fi
    if [ "${#selected[@]}" -eq 0 ]; then
        echo "No installed apps found on GitHub."
        read -p "Press Enter to continue..."
        return
    fi
    for i in "${selected[@]}"; do
        echo "${repos[i]%_android} [Installed]"
    done
    echo
    echo "1) Update all apps"
    echo "0) Back"
    read -p "Choose what to do: " choice
    [ "$choice" = 1 ] || return
    clear
    SELF_WORK=""
    SELF_ZIP=""
    for i in "${selected[@]}"; do
        repo="${repos[i]}"
        if download_archive "$user" "$repo" "${branches[i]}"; then
            if install_zip "$archive" "$work/extract" "$repo"; then
                if [ -n "$SELF_WORK" ]; then
                    self_download="$work"
                    continue
                fi
                updated=$((updated+1))
            else
                failures+=("$repo")
            fi
            rm -rf "$work"
        else
            failures+=("$repo")
        fi
    done
    update_shortcuts
    echo
    echo "Updated: $updated"
    echo "Failed: ${#failures[@]}"
    for repo in "${failures[@]}"; do echo "Failed: $repo"; done
    if [ -n "$SELF_WORK" ]; then
        echo "zip2app update pending."
        read -p "Press Enter to continue..."
        exec bash "$SELF_WORK/update.sh" "$SELF_WORK" "$ROOT_SCRIPT" "$APP_SCRIPT" "$SELF_ZIP" "$self_download"
    fi
    read -p "Press Enter to continue..."
}

browse_apps() {
    local user="$1" mode="${2:-apps}" page=1 response rows count choice repo branch name url tmp i
    local heading filter prompt
    case "$mode" in
        apps) heading="Download apps"; filter=apps; prompt="Choose an app: " ;;
        all) heading="All repositories"; filter=all; prompt="Choose a repository: " ;;
        other) heading="Repositories without apps"; filter=other; prompt="Choose a repository: " ;;
        *) return ;;
    esac
    local -a repos=() branches=()
    if ! load_repositories "$user" "$filter"; then
        read -p "Press Enter to continue..."
        return
    fi
    while true; do
        clear
        echo "$heading"
        echo
        if [ "${#repos[@]}" -eq 0 ]; then
            if [ "$mode" = apps ]; then echo "No apps found."; else echo "No repositories found."; fi
        fi
        for i in "${!repos[@]}"; do
            name="${repos[i]}"
            if [ "$mode" = apps ]; then
                name="${name%_android}"
                if app_installed "${repos[i]}"; then
                    name="$name [Installed]"
                fi
            fi
            echo "$((i+1))) $name"
        done
        echo
        echo "0) Back"
        read -p "$prompt" choice
        case "$choice" in 0|"") return ;; esac
        [[ "$choice" =~ ^[1-9][0-9]{0,5}$ ]] || continue
        [ "$choice" -le "${#repos[@]}" ] || continue
        i=$((choice-1))
        repo="${repos[i]}"
        branch="${branches[i]}"
        clear
        if [ "$mode" = apps ]; then echo "${repo%_android}"; else echo "$repo"; fi
        echo
        local action work archive saved verb
        if [ "$mode" = apps ]; then
            if app_installed "$repo"; then
                verb="Update"
            else
                verb="Install"
            fi
            echo "1) $verb"
            echo "2) Download"
            echo "3) Download and ${verb,,}"
            echo "0) Back"
            read -p "Choose what to do: " action
            case "$action" in 1|2|3) ;; *) continue ;; esac
        else
            echo "1) Download"
            echo "0) Back"
            read -p "Choose what to do: " action
            [ "$action" = 1 ] || continue
            action=2
        fi
        clear
        if ! download_archive "$user" "$repo" "$branch"; then
            read -p "Press Enter to continue..."
            continue
        fi
        if [ "$action" != 1 ]; then
            saved="$APP_DIR/zip_downloaded/$(basename "$archive")"
            if save_download "$archive" "$saved"; then
                echo "Saved in zip_downloaded/"
            else
                rm -f "$saved.part"
                rm -rf "$work"
                echo "Cannot save ZIP."
                read -p "Press Enter to continue..."
                continue
            fi
        fi
        if [ "$action" != 2 ]; then
            SELF_WORK=""
            SELF_ZIP=""
            install_zip "$archive" "$work/extract" "$repo"
            if [ -n "$SELF_WORK" ]; then
                exec bash "$SELF_WORK/update.sh" "$SELF_WORK" "$ROOT_SCRIPT" "$APP_SCRIPT" "$SELF_ZIP" "$work"
            fi
            update_shortcuts
        fi
        rm -rf "$work"
        read -p "Press Enter to continue..."
    done
}

browse_repositories() {
    local user="$1" choice
    while true; do
        clear
        echo "Browse repositories"
        echo
        echo "1) All repositories"
        echo "2) Repositories without apps"
        echo "0) Back"
        read -p "Choose what to do: " choice
        case "$choice" in
            1) browse_apps "$user" all ;;
            2) browse_apps "$user" other ;;
            0|"") return ;;
        esac
    done
}

download_menu() {
    local choice user new_user
    if ! download_ready; then
        clear
        echo "Missing dependencies: curl / jq."
        echo "Please run Setup / Update (9)."
        read -p "Press Enter to continue..."
        return
    fi
    while true; do
        clear
        user=$(github_user)
        echo "GitHub repositories"
        echo "GitHub: $user"
        echo
        echo "1) Browse apps"
        echo "2) Browse repositories"
        echo "3) Change GitHub user"
        echo "4) Restore default user"
        echo "0) Back"
        read -p "Choose what to do: " choice
        case "$choice" in
            1) browse_apps "$user" ;;
            2) browse_repositories "$user" ;;
            3)
                clear
                echo "Current: $user"
                read -p "GitHub user (0 or Enter to cancel): " new_user
                case "$new_user" in 0|"") continue ;; esac
                if valid_user "$new_user"; then
                    if printf '%s\n' "$new_user" > "$CONFIG.tmp"; then
                        if mv -f "$CONFIG.tmp" "$CONFIG"; then
                            continue
                        fi
                    fi
                    rm -f "$CONFIG.tmp"
                    echo "Cannot save GitHub user."
                else
                    echo "Invalid GitHub user."
                fi
                read -p "Press Enter to continue..."
                ;;
            4)
                clear
                echo "Restore default: $DEFAULT_GITHUB_USER"
                echo "1) Confirm"
                echo "0) Back"
                read -p "Choose what to do: " choice
                if [ "$choice" = 1 ]; then
                    if ! rm -f "$CONFIG"; then
                        echo "Cannot restore default."
                        read -p "Press Enter to continue..."
                    fi
                fi
                ;;
            0|"") return ;;
        esac
    done
}

prepare_self_update() {
    local source="$1" work
    [ -f "$source" ] || return 1
    bash -n "$source" || return 1
    work=$(mktemp -d "${TMPDIR:-$PREFIX/tmp}/zip2app.XXXXXX") || return 1
    if ! cp "$source" "$work/new.sh"; then
        rm -rf "$work"
        return 1
    fi
    if ! cat > "$work/update.sh" <<'UPDATER'
#!/data/data/com.termux/files/usr/bin/bash
work="$1"
root="$2"
app="$3"
archive="$4"
download_work="${5:-}"
root_exists=0
fail() {
    echo "Update failed."
    if [ -n "$download_work" ]; then rm -rf "$download_work"; fi
    rm -f "$root.new" "$app.new"
    rm -rf "$work"
    read -p "Press Enter to continue..."
    exec bash "$app"
}
if [ -f "$root" ]; then
    cp "$root" "$work/root.old" || fail
    root_exists=1
fi
cp "$app" "$work/app.old" || fail
cp "$work/new.sh" "$root.new" || fail
cp "$work/new.sh" "$app.new" || fail
chmod +x "$root.new" "$app.new" || fail
mv -f "$root.new" "$root" || fail
if ! mv -f "$app.new" "$app"; then
    if [ "$root_exists" = 1 ]; then
        mv -f "$work/root.old" "$root" || echo "Root restore failed."
    else
        rm -f "$root"
    fi
    fail
fi
rm -f "$archive"
if [ -n "$download_work" ]; then rm -rf "$download_work"; fi
rm -rf "$work"
echo "zip2app updated."
exec bash "$app"
UPDATER
    then
        rm -rf "$work"
        return 1
    fi
    if [ ! -s "$work/update.sh" ]; then
        rm -rf "$work"
        return 1
    fi
    SELF_WORK="$work"
}

save_download() {
    cp "$1" "$2.part" || return 1
    mv -f "$2.part" "$2"
}

install_zip() {
    local zipfile="$1" extract="$2" expected="${3:-}"
    local app_dir wrapper wrapper_name normalized app_name
    echo "Processing: $(basename "$zipfile")"
    rm -rf "$extract"
    mkdir -p "$extract" || return 1
    if ! unzip -q "$zipfile" -d "$extract"; then
        echo "Extraction failed."
        return 1
    fi
    app_dir="$(find "$extract" -type d -name '*_android' | head -n 1)"
    if [ -z "$app_dir" ]; then
        wrapper="$(find "$extract" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
        wrapper_name="$(basename "$wrapper")"
        if [[ "$wrapper_name" =~ ^([A-Za-z0-9_.-]+_android)-.+$ ]]; then
            normalized="${BASH_REMATCH[1]}"
            if mv "$wrapper" "$extract/$normalized"; then
                app_dir="$extract/$normalized"
            fi
        fi
    fi
    if [ -z "$app_dir" ]; then
        if [ -f "$extract/zip2app.sh" ]; then
            app_dir="$extract"
        fi
    fi
    if [ -z "$app_dir" ]; then
        echo "No *_android folder found. Skipped."
        if [ -z "$expected" ]; then rm -f "$zipfile"; fi
        return 1
    fi
    app_name="$(basename "$app_dir")"
    if [ "$app_dir" = "$extract" ]; then app_name=zip2app_android; fi
    if [ -n "$expected" ]; then
        if [ "$app_name" != "$expected" ]; then
            echo "Unexpected app in ZIP."
            return 1
        fi
    fi
    if [ "$app_name" = zip2app_android ]; then
        if [ -n "$SELF_WORK" ]; then
            echo "Another zip2app update already queued."
        elif prepare_self_update "$app_dir/zip2app.sh"; then
            SELF_ZIP="$zipfile"
            echo "zip2app update queued."
        else
            echo "Invalid zip2app update."
            return 1
        fi
        return 0
    fi
    echo "Found app: $app_name"
    rm -rf "$ROOT_DIR/$app_name" || return 1
    if ! cp -r "$app_dir" "$ROOT_DIR/"; then
        echo "Installation failed."
        return 1
    fi
    rm -f "$zipfile"
    echo "Installed: $app_name"
    echo
}

echo
echo "Updating Termux shortcuts..."
echo

update_shortcuts

echo
echo "Shortcuts updated."
echo
read -p "Press Enter to continue..."

while true; do
    clear

    echo
    echo "zip2app_android"
    echo
    echo "1) Install apps from zip files"
    echo "3) Install / Download from GitHub"
    echo "5) Update all apps from GitHub"
    echo "9) First-time Setup / Update Setup"
    echo "0) Exit"
    echo

    read -p "Choose what to do: " choice

    case "$choice" in

        1)
            clear

            echo "Install apps from zip files"
            echo

            found_zip=0
            SELF_WORK=""
            SELF_ZIP=""

            mkdir -p tmp_extract

            for zipfile in zip_files/*.zip; do
                [ -f "$zipfile" ] || continue

                found_zip=1

                install_zip "$APP_DIR/$zipfile" "$APP_DIR/tmp_extract"
            done

            rm -rf tmp_extract

            if [ -n "$SELF_WORK" ]; then
                exec bash "$SELF_WORK/update.sh" "$SELF_WORK" "$ROOT_SCRIPT" "$APP_SCRIPT" "$SELF_ZIP"
            fi

            if [ "$found_zip" = "0" ]; then
                echo "No zip files found in zip_files folder."
                echo
            fi

            echo "Updating Termux shortcuts..."
            echo

            update_shortcuts

            echo
            echo "Shortcuts updated."
            echo
            echo "Done."
            echo
            read -p "Press Enter to continue..."
            ;;

        3)
            download_menu
            ;;

        5)
            update_all_apps
            ;;

        9)
            clear

            echo "First-time Setup / Update Setup"
            echo

            if [ ! -d "$HOME/storage/shared" ]; then
                echo "Setting up storage..."
                termux-setup-storage
            else
                echo "Storage is already configured."
            fi

            echo
            echo "Updating Termux..."
            pkg update -y
            pkg upgrade -y

            echo
            echo "Installing dependencies..."
            pkg install unzip -y
            pkg install curl -y
            pkg install jq -y

            if ! download_ready; then
                echo "GitHub repositories unavailable."
                echo "Missing dependencies: curl / jq."
                echo "ZIP installation remains available."
            fi

            mkdir -p zip_files zip_downloaded

            update_shortcuts

            echo
            echo "Setup completed."
            echo
            read -p "Press Enter to continue..."
            ;;

        0|"")
            clear
            exit 0
            ;;

        *)
            echo
            echo "Invalid choice."
            sleep 1
            ;;
    esac
done

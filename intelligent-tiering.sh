#!/bin/bash
shopt -s dotglob nullglob
shopt -s extglob

SCREENSHOTS="$HOME/Pictures/Screenshots"
DOWNLOADS="$HOME/Downloads"

REQUIRED_DIR=("Tiers" "Tiers/1-Standard-IA" "Tiers/2-Glacier" "Tiers/3-Deep-Archive" "Tiers/0-Object-Lock" "Tiers/logs")

# For logging
MONTH_YEAR=$(date +"%Y-%m")

# For Tracking
MOVED=0
TRASHED=0
FAILED=0
EXIT_STATUS=0

# For retrieve, trash, lock, and unlock
if [[ $1 == "retrieve" || $1 == "trash" || $1 == "lock" || $1 == "unlock" ]]; then
    FILE_DIR=$(realpath -m "$2" 2>/dev/null)
    FILE_NAME=$(basename "$FILE_DIR")
    BUCKET_DIR=$(printf '%s\n' "$FILE_DIR" | grep -oE "^$SCREENSHOTS/|^$DOWNLOADS/" | grep -oE "^$SCREENSHOTS|^$DOWNLOADS")
    BUCKET_NAME=$(basename "$BUCKET_DIR")
    FILE_DIR_SHORTCUT="${FILE_DIR/#$HOME/\~}"

    # General Edge Cases
    if [[ ! -e "$FILE_DIR" ]]; then
        echo "tier: GENERAL ERROR: <$FILE_DIR_SHORTCUT> does not exist" >&2
        
        exit 1
    fi

    if [[ -z "$BUCKET_DIR" ]]; then
        echo "tier: GENERAL ERROR: <$FILE_DIR_SHORTCUT> is outside of Screenshots and Downloads" >&2

        exit 1
    fi

    for req_dir in "${REQUIRED_DIR[@]}"; do
        if [[ "$FILE_DIR" == "$BUCKET_DIR/$req_dir" ]]; then
            echo "tier: GENERAL ERROR: you should not touch <$req_dir>" >&2

            exit 1
        fi
    done

    if [[ "$FILE_DIR" == "$BUCKET_DIR/Tiers/0-Object-Lock"* && "$1" != "unlock" ]]; then
        if [[ "$1" == "retrieve" ]]; then
            echo "tier: RETRIEVE ERROR: <$FILE_DIR_SHORTCUT> is locked. Unlock it first" >&2
        elif [[ "$1" == "trash" ]]; then
            echo "tier: TRASH ERROR: <$FILE_DIR_SHORTCUT> is locked. It cannot be deleted" >&2
        elif [[ "$1" == "lock" ]]; then
            echo "tier: LOCK ERROR: <$FILE_DIR_SHORTCUT> is already locked" >&2
        fi
        
        exit 1
    fi
fi

display_tier_help() {
    echo "tier: S3-style lifecycle tiering for Screenshots and Downloads"
    echo ""
    echo "Usage:"
    echo "  tier <command> [options]"
    echo ""
    echo "Commands:"
    echo "  run                  Move items to the right tier based on their age"
    echo "  run --dry-run        Show what \"run\" would do, without moving anything"
    echo "  status               Show how many items are in each tier"
    echo "  retrieve <path>      Move an item straight back to its bucket's main folder"
    echo "  trash <path>         Send an item to the Trash (logged)"
    echo "  lock <path>          Move an item into Object-Lock (never moved or trashed)"
    echo "  unlock <path>        Take an item out of Object-Lock, back to the main folder"
    echo "  help                 Show this message"
    echo ""
    echo "Tiers (by age):"
    echo "  <Bucket>             0 to 7 days      (the bucket's main folder)"
    echo "  1-Standard-IA        8 to 14 days"
    echo "  2-Glacier            15 to 30 days"
    echo "  3-Deep-Archive       31 to 60 days"
    echo "  Trash                61+ days"
    echo "  0-Object-Lock        forever"
    echo ""
    echo "Buckets:"
    echo "  ~/Pictures/Screenshots"
    echo "  ~/Downloads"
    echo ""
    echo "Automatic runs:"
    echo "  Runs daily at 12:00 AM. Missed runs happen after login or wake-up."
    echo "  Check:   systemctl --user list-timers"
    echo "  Pause:   systemctl --user stop tier.timer   (resumes at next login)"
    echo "  Resume:  systemctl --user start tier.timer"
    echo ""
    echo "Examples:"
    echo "  tier run --dry-run"
    echo "  tier status"
    echo "  tier lock ~/Downloads/Tiers/1-Standard-IA/CV.pdf"
    echo "  tier retrieve \"$HOME/Pictures/Screenshots/Tiers/2-Glacier/photo.png\""
    echo "  tier trash ~/Downloads/old-installer.deb"
    echo ""
    echo "Notes:"
    echo "  <path> must be a full path inside one of the buckets."
    echo "  Tip: drag a file from the Files app into Terminal to paste its path."
    echo "  Or right-click files in Files > Scripts > Tier to lock, unlock, retrieve, or trash."
    echo "  Logs: <bucket>/Tiers/logs/"
    echo "  Locked items can't be moved or trashed. Unlock them first."
}

log_event() {
    local status=$1
    local file=$2
    local current_tier=$3
    local target_tier=$4
    local bucket=$5

    if [[ $status -eq 0 ]]; then
        printf "[%s] <%s> from %s moved to %s SUCCESSFULLY\n" "$(date +"%Y-%m-%d %H:%M:%S")" "$file" "$(basename "$current_tier")" "$target_tier" >> "$bucket/Tiers/logs/$MONTH_YEAR intelligent-tiering.log"

        if [[ $target_tier != "Trash" ]]; then
            MOVED=$(("$MOVED" + 1))
        else
            TRASHED=$(("$TRASHED" + 1))
        fi
    else
        printf "[%s] <%s> from %s moved to %s UNSUCCESSFULLY. Exit Status: %d\n" "$(date +"%Y-%m-%d %H:%M:%S")" "$file" "$(basename "$current_tier")" "$target_tier" "$status" >> "$bucket/Tiers/logs/$MONTH_YEAR intelligent-tiering.log"

        FAILED=$(("$FAILED" + 1))
        EXIT_STATUS=1
    fi
}

get_age() {
    if [[ $(stat -c %W "$1") -eq 0 ]]; then
        echo "Unknown btime"
    else
        local age=$(( ($(date +%s) - $(stat -c %W "$1")) / 86400 ))
        echo "$age"
    fi
}

get_target_tier() {
    local age=$1

    if [[ $age -le 7 ]]; then
        echo "Too Young"
    elif [[ $age -ge 8 && $age -le 14 ]]; then
        echo "1-Standard-IA"
    elif [[ $age -ge 15 && $age -le 30 ]]; then
        echo "2-Glacier"
    elif [[ $age -ge 31 && $age -le 60 ]]; then
        echo "3-Deep-Archive"
    elif [[ $age -ge 61 ]]; then
        echo "Trash"
    fi
}

do_retrieve_mode() {
    local file_directory=$1
    local bucket=$2
    local filename=$3
    local dirname=$4

    cp -a "$file_directory" "$bucket/$filename"
    local status=$?
    log_event "$status" "$filename" "$dirname" "$(basename "$bucket")" "$bucket"

    if [[ $status -eq 0 ]]; then
        rm -rf "$file_directory"
    fi

    tail -n 1 "$BUCKET_DIR/Tiers/logs/$MONTH_YEAR intelligent-tiering.log"
}

change_tier() {
    local file_directory="$1" # dirname/filename (Full path)
    local bucket="$2" # Screenshots or Downloads? (Full Path)
    local target_tier="$3" # Tier Level (Name)
    local is_retrieve="$4" # true or empty

    local file=$(basename "$file_directory") #filename
    local dirname="$(dirname "$file_directory")" #dirname or SOURCE
    local target_dir="$bucket/Tiers/$target_tier" # DESTINATION
    if [[ "$is_retrieve" ]]; then
        target_dir="$bucket"
    fi

    local file_len="${#file}" # File length
    local files_parenthesis=( "$target_dir/("+([0-9])") $file" ) # List of files with parenthesis

    if [[ "$target_tier" == "Trash" ]]; then
        gio trash "$file_directory"
        log_event "$?" "$file" "$dirname" "Trash" "$bucket"

        return 0
    fi

    if [[ ${#files_parenthesis[@]} -ge 1 ]]; then
        local numbers=()
        local i=0
        local biggest_num=1

        for item in "${files_parenthesis[@]}"; do
            local file_item=$(basename "$item")
            local digit=$((${#file_item} - $((file_len + 3))))

            if [[ ${file_item:$digit + 3:$file_len} == "$file" ]]; then
                numbers[$i]=${file_item:1:$digit}
                i=$(($i + 1))
            fi
        done

        for number in "${numbers[@]}"; do
            if [[ $number -gt $biggest_num ]]; then 
                biggest_num=$number
            fi
        done

        if [[ $is_retrieve ]]; then
            do_retrieve_mode "$file_directory" "$bucket" "($(($biggest_num + 1))) $file" "$dirname"
        else
            mv "$file_directory" "$target_dir/($(($biggest_num + 1))) $file"
            log_event "$?" "($(($biggest_num + 1))) $file" "$dirname" "$target_tier" "$bucket"
        fi
    elif [[ -e "$target_dir/$file" ]]; then
        if [[ $is_retrieve ]]; then
            do_retrieve_mode "$file_directory" "$bucket" "(1) $file" "$dirname"
        else
            mv "$file_directory" "$target_dir/(1) $file"
            log_event "$?" "(1) $file" "$dirname" "$target_tier" "$bucket"
        fi
    else
        if [[ $is_retrieve ]]; then
            do_retrieve_mode "$file_directory" "$bucket" "$file" "$dirname"
        else
            mv "$file_directory" "$target_dir/$file"
            log_event "$?" "$file" "$dirname" "$target_tier" "$bucket"
        fi
    fi
}

if [[ "$#" -eq 0 || ("$#" -eq 1 && "$1" == "help") ]]; then # tier or tier help
    display_tier_help

    exit 0
elif [[ ("$#" -eq 1 && "$1" == "run") || ("$#" -eq 2 && "$1" == "run" && "$2" == "auto") ]]; then # tier run
    IS_DRY_RUN=
    
    # For logging
    if [[ "$2" == "auto" ]]; then
        METHOD="automatic"
    else
        METHOD="manual"
    fi
elif [[ "$#" -eq 2 && "$1" == "run" && "$2" == "--dry-run" ]]; then # tier run --dry-run
    IS_DRY_RUN=true
elif [[ "$#" -eq 1 && "$1" == "status" ]]; then # tier status
    tiers=(".")
    tiers+=("${REQUIRED_DIR[@]:1:4}")
    buckets=("$SCREENSHOTS" "$DOWNLOADS")
    counter=0

    for bucket in "${buckets[@]}"; do
        base_bucket=$(basename "$bucket")
        total=0

        printf "\n::::%s::::\n" "$base_bucket"
        for tier in "${tiers[@]}"; do
            counter=0
            for file in "$bucket/$tier"/*; do
                if [[ "$(basename "$file")" == "Tiers" ]]; then
                    continue
                fi

                counter=$((counter + 1))
                total=$((total + 1))
            done

            base_tier=$(basename "$tier")
            if [[ $base_tier == "." ]]; then
                printf "%-14s%6d\n" "$base_bucket/" "$counter"
                continue
            fi
            printf "%-14s%6d\n" "$base_tier" "$counter"
        done

        printf "%-14s%6d\n" "====Total====" "$total"
    done

    exit 0
elif [[ "$#" -eq 2 && "$1" == "retrieve" ]]; then # tier retrieve <path>
    # Retrieve Edge Case
    if [[ "$(dirname "$FILE_DIR")" == "$BUCKET_DIR" ]]; then
        echo "tier: RETRIEVE ERROR: <$FILE_DIR_SHORTCUT> is already in the main directory" >&2

        exit 1
    fi

    change_tier "$FILE_DIR" "$BUCKET_DIR" "$BUCKET_NAME" "true"

    exit $EXIT_STATUS
elif [[ "$#" -eq 2 && "$1" == "trash" ]]; then #tier trash <path>
    change_tier "$FILE_DIR" "$BUCKET_DIR" "Trash"
    tail -n 1 "$BUCKET_DIR/Tiers/logs/$MONTH_YEAR intelligent-tiering.log"

    exit $EXIT_STATUS
elif [[ "$#" -eq 2 && "$1" == "lock" ]]; then #tier lock <path>
    change_tier "$FILE_DIR" "$BUCKET_DIR" "0-Object-Lock" 
    tail -n 1 "$BUCKET_DIR/Tiers/logs/$MONTH_YEAR intelligent-tiering.log"

    exit $EXIT_STATUS
elif [[ "$#" -eq 2 && "$1" == "unlock" ]]; then #tier unlock <path>
    # Unlock Edge Case
    if [[ "$FILE_DIR" != "$BUCKET_DIR/Tiers/0-Object-Lock"* ]]; then
        echo "tier: UNLOCK ERROR: <$FILE_DIR_SHORTCUT> is already unlocked" >&2

        exit 1
    fi

    change_tier "$FILE_DIR" "$BUCKET_DIR" "$BUCKET_NAME" "true"

    exit $EXIT_STATUS
else # tier invalid command
    invalid_commands="$@"
    printf "tier: GENERAL ERROR: tier %s is an invalid command\nRun 'tier help' to see all commands.\n" "$invalid_commands" >&2

    exit 1
fi

do_intelligent_tiering() {
    local bucket=$1
    local current_tier=$2
    local to_loop=""
    if [[ "$(basename "$bucket")" == "$current_tier" ]]; then
        local to_loop="$bucket/"
    else
        local to_loop="$bucket/Tiers/$current_tier/"
    fi

    for file in "$to_loop"*; do
        if [[ "$file" == "$bucket/Tiers" ]]; then
            continue
        fi

        local age=$(get_age "$file")
        if [[ $age == "Unknown btime" ]]; then
            continue
        fi

        local target_tier=$(get_target_tier "$age")

        if [[ $IS_DRY_RUN ]]; then
            if [[ "$target_tier" != "Too Young" && "$current_tier" != "$target_tier" ]]; then
                printf "[%d days old | %s] <%s> from %s would move to %s\n" "$age" "$(basename "$bucket")" "$(basename "$file")" "$(basename "$current_tier")" "$target_tier"
                WOULD_MOVE=true
            fi

            continue
        fi

        if [[ "$target_tier" == "Too Young" ]]; then
            continue
        else
            if [[ "$current_tier" != "$target_tier" ]]; then
                change_tier "$file" "$bucket" "$target_tier"
            fi
        fi
    done
}

do_intelligent_tiering_helper() {
    # Resets bucket level
    WOULD_MOVE=
    MOVED=0
    TRASHED=0
    FAILED=0

    local bucket=$1
    local bucket_name=$(basename "$1")

    for req_dir in "${REQUIRED_DIR[@]}"; do
        if [[ ! -d "$1/$req_dir" ]]; then
            mkdir "$1/$req_dir"
        fi
    done

    if [[ ! "$IS_DRY_RUN" ]]; then
        printf "=== <%s> run started (%s) %s ===\n" "$bucket_name" "$METHOD" "$(date +"%Y-%m-%d %H:%M:%S")" >> "$bucket/Tiers/logs/$MONTH_YEAR intelligent-tiering.log"
    fi

    do_intelligent_tiering "$bucket" "$bucket_name"
    do_intelligent_tiering "$bucket" "1-Standard-IA"
    do_intelligent_tiering "$bucket" "2-Glacier"
    do_intelligent_tiering "$bucket" "3-Deep-Archive"

    if [[ ! "$IS_DRY_RUN" ]]; then
        printf "Summary: %d moved, %d trashed, %d failed\n" "$MOVED" "$TRASHED" "$FAILED" >> "$bucket/Tiers/logs/$MONTH_YEAR intelligent-tiering.log"
        printf "=== <%s> run ended (%s) %s ===\n" "$bucket_name" "$METHOD" "$(date +"%Y-%m-%d %H:%M:%S")" >> "$bucket/Tiers/logs/$MONTH_YEAR intelligent-tiering.log"

        if [[ $MOVED -gt 0 || $TRASHED -gt 0 || $FAILED -gt 0 ]]; then
            if [[ $FAILED -gt 0 ]]; then
                local urgency="critical"
                local icon="dialog-warning"
            else
                local urgency="normal"
                local icon="emblem-default"
            fi

            local try=0
            while true; do
                notify-send -u "$urgency" -a 'Intelligent Tiering' -i "$icon" -t 5000 "$bucket_name" "$MOVED moved, $TRASHED trashed, $FAILED failed"
                local status=$?

                if [[ $status -eq 0 ]]; then
                    break
                else
                    try=$(($try + 1))

                    if [[ $try -eq 5 ]]; then
                        break
                    fi

                    sleep 3
                    fi
            done
        fi
    fi

    if [[ "$WOULD_MOVE" != true && $IS_DRY_RUN ]]; then
        echo "tier: there is nothing to move in $bucket_name"
    fi
} 

do_intelligent_tiering_helper "$SCREENSHOTS"
do_intelligent_tiering_helper "$DOWNLOADS"

exit $EXIT_STATUS
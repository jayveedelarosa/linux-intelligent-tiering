#!/bin/bash

FILES="$NAUTILUS_SCRIPT_SELECTED_FILE_PATHS"
if [[ -z "$FILES" ]]; then
    printf "tier-menu: GENERAL ERROR: no files were passed in\nUse it from Files: select files, then right-click > Scripts > Tier\n" >&2

    exit 1
fi

CHOICE=$(zenity --list \
    --title="Select Tier Command" \
    --text="How should these files be handled?" \
    --radiolist \
    --column="Pick" --column="Command" --column="Description" \
    TRUE  "Lock" "Lock item (never moved or trashed)" \
    FALSE "Unlock" "Unlock item (back to main folder)" \
    FALSE "Retrieve"  "Return to main folder" \
    FALSE "Trash"  "Move to Trash" \
    --width=450 --height=350)
CHOICE_STATUS="$?"

N_FILES=$(printf "%s" "$FILES" | wc -l) 
case "$CHOICE" in
    "Lock")
        COMMAND="lock"
        ;;
    "Unlock")
        COMMAND="unlock"
        ;;
    "Retrieve")
        COMMAND="retrieve"
        ;;
    "Trash")
        COMMAND="trash"

        if ! zenity --question --title="Tier Trash" --text="Move $N_FILES file/s to Trash?"; then
            exit 0
        fi

        ;;
    *)
        exit 0

        ;;
esac

FILE_COUNTER=1
FAILED_FILE_COUNTER=0

SUCCESS_COUNT=0
FAILURE_COUNT=0
declare -A FAILED_FILES

MESSAGE=""

while [[ $FILE_COUNTER -le $N_FILES ]]; do
    current_file=$(printf "%s\n" "$FILES" | head -n $FILE_COUNTER | tail -n 1)
    result=$($HOME/.local/bin/tier $COMMAND "$current_file" 2>&1)
    status=$?

    if [[ $status -eq 0 ]]; then
        SUCCESS_COUNT=$(($SUCCESS_COUNT + 1))
    else
        FAILURE_COUNT=$(($FAILURE_COUNT + 1))
        FAILED_FILES[$(basename "$current_file")]=$result
    fi

    percent=$(( ($FILE_COUNTER * 100) / $N_FILES ))    
    echo "$percent"
    echo "# Processing file $FILE_COUNTER of $N_FILES..."

    FILE_COUNTER=$(($FILE_COUNTER + 1))
done > >(zenity --progress \
--title="Tier $CHOICE Running" \
--text="Preparing..." \
--percentage=0 \
--auto-close \
--auto-kill \
--width=450
)

if [[ $FAILURE_COUNT -gt 0 ]]; then
    icon="error"

    for file in "${!FAILED_FILES[@]}"; do
        if [[ $FAILED_FILE_COUNTER -ge 5 ]]; then
            MESSAGE="$MESSAGE...and $(($FAILURE_COUNT - 5)) more failures"

            break
        fi

        MESSAGE="$MESSAGE-$file:
${FAILED_FILES[$file]}

"
        FAILED_FILE_COUNTER=$(($FAILED_FILE_COUNTER + 1))
    done
else
    icon="info"
fi

zenity --$icon --width=500 --height=250 --no-markup --title="Tier $CHOICE Complete" --text="Successful files: $SUCCESS_COUNT

Failed Files: $FAILURE_COUNT
$MESSAGE"
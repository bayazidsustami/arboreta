#!/usr/bin/env bash
# Tectonic Compiler: Treats each source line as a tectonic plate.
# Syntax errors trigger visual earthquakes that fracture and reshape the
# program's own AST into a shifting volcanic/island chain.
set -u

# Optional path to a source file; if omitted, uses a built-in demo program with syntax faults.
SRC_FILE="${1:-}"
DEMO_CODE=$'let magma = 10\nlet crust = magma + 5\nif crust > 10 {\n  emit "eruption" (broken syntax\n  crust = crust * 2\n}\nlet arc = crust - 3\nemit arc\nend'

# ANSI visual helpers for terminal motion, color, and clean cursor handling.
ESC=$'\033'
RESET="${ESC}[0m"
BOLD="${ESC}[1m"
DIM="${ESC}[2m"
RED="${ESC}[31m"
GREEN="${ESC}[32m"
YELLOW="${ESC}[33m"
BLUE="${ESC}[34m"
MAGENTA="${ESC}[35m"
CYAN="${ESC}[36m"

cleanup() {
  printf "%s%s\n" "${ESC}[?25h" "${RESET}"
}
trap cleanup EXIT
printf "%s" "${ESC}[?25l"

# Load source lines into an array.
mapfile -t LINES < <(
  if [[ -n "$SRC_FILE" && -r "$SRC_FILE" ]]; then
    cat "$SRC_FILE"
  else
    printf "%s\n" "$DEMO_CODE"
  fi
)

NUM_LINES=${#LINES[@]}
if (( NUM_LINES == 0 )); then
  echo "Empty source: no tectonic plates to subduct." >&2
  exit 1
fi

# Per-plate tectonic & AST state:
# stress[i]: accumulated strain before rupture (threshold = 3)
# drift[i]: horizontal tectonic offset / drift velocity indicator
# island[i]: which island chain cluster (0..N) this plate belongs to
# fractured[i]: 1 if faulted by an earthquake, 0 otherwise
# ast_kind[i]: parsed AST node type for the line
declare -a stress drift island fractured ast_kind
for (( i=0; i<NUM_LINES; i++ )); do
  stress[i]=0
  drift[i]=0
  island[i]=$i
  fractured[i]=0
  ast_kind[i]="Stmt"
done

# Validate a single source line using lightweight rule checks (balance, keywords, syntax).
check_line_syntax() {
  local line="$1"
  local trimmed="${line#"${line%%[![:space:]]*}"}"
  trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"

  [[ -z "$trimmed" || "$trimmed" == \#* || "$trimmed" == //* ]] && {
    echo "NoOp|OK"
    return 0
  }

  # Count parentheses and braces to catch unclosed/mismatched delimiters.
  local parens=0 braces=0 ch
  for (( k=0; k<${#trimmed}; k++ )); do
    ch="${trimmed:k:1}"
    case "$ch" in
      "(") ((parens++)) ;;
      ")") ((parens--)) ;;
      "{") ((braces++)) ;;
      "}") ((braces--)) ;;
    esac
    (( parens < 0 || braces < 0 )) && {
      echo "FaultNode|ERR:Unmatched delimiter"
      return 1
    }
  done
  (( parens != 0 || braces != 0 )) && {
    echo "FaultNode|ERR:Unclosed block/group"
    return 1
  }

  # Classify valid statements into AST node kinds.
  if [[ "$trimmed" =~ ^let[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]*= ]]; then
    echo "VarDecl|OK"
    return 0
  elif [[ "$trimmed" =~ ^if[[:space:]]+.+\{$ ]]; then
    echo "IfBranch|OK"
    return 0
  elif [[ "$trimmed" == "}" || "$trimmed" == "end" ]]; then
    echo "BlockEnd|OK"
    return 0
  elif [[ "$trimmed" =~ ^emit[[:space:]]+ ]]; then
    echo "EmitCall|OK"
    return 0
  else
    echo "SyntaxFault|ERR:Unrecognized construct"
    return 1
  fi
}

# Trigger a visual earthquake: shake the terminal, fracture plates, and split AST islands.
trigger_earthquake() {
  local epicenter=$1
  local mag=$2
  local quake_chars=("~" "^" "/" "\\" "*" "#")

  fractured[$epicenter]=1
  drift[$epicenter]=$(( drift[$epicenter] + (epicenter % 2 == 0 ? 2 : -2) ))

  # Propagate seismic slip to neighboring plates and split island IDs along the fault.
  for (( j=0; j<NUM_LINES; j++ )); do
    local dist=$(( j - epicenter ))
    (( dist < 0 )) && dist=$(( -dist ))
    if (( dist <= 1 )); then
      drift[$j]=$(( drift[$j] + (j < epicenter ? -1 : 1) ))
      if (( j > epicenter )); then
        island[$j]=$(( island[$j] + 100 + mag ))
        fractured[$j]=1
      fi
    fi
  done

  # Visual tremor frames on the terminal.
  local frame shake_pad qsym
  for frame in 1 2 3 4; do
    shake_pad=""
    (( frame % 2 == 1 )) && shake_pad="   "
    qsym="${quake_chars[(epicenter + frame) % ${#quake_chars[@]}]}"
    printf "%s%s%s%s>>> SEISMIC TREMOR M%.1f AT PLATE L%02d %s %s %s <<<%s\n" \
      "${ESC}[1A${ESC}[2K" "$shake_pad" "${BOLD}${RED}" "$qsym" "$mag" "$((epicenter+1))" "$qsym" "$qsym" "$qsym" "${RESET}"
    sleep 0.09
  done
}

# Render the shifting island chain & fractured AST topology.
render_island_ast() {
  local pass=$1
  printf "\n%s%s=== TECTONIC AST ISLAND CHAIN (Pass %d) ===%s\n" "${BOLD}${CYAN}" "" "$pass" "${RESET}"

  local prev_island=""
  local idx
  for (( idx=0; idx<NUM_LINES; idx++ )); do
    local isl="${island[$idx]}"
    local d="${drift[$idx]}"
    local pad=""
    local abs_d=$(( d < 0 ? -d : d ))
    (( abs_d > 6 )) && abs_d=6
    for (( s=0; s<abs_d; s++ )); do
      pad="${pad} "
    done

    # Insert an ocean rift / strait whenever the island ID shifts between plates.
    if [[ -n "$prev_island" && "$prev_island" != "$isl" ]]; then
      printf "  %s~ ~ ~ ~ ~ ~ [ RIFT STRAIT / SUBDUCTION TRENCH ] ~ ~ ~ ~ ~ ~%s\n" "${BLUE}" "${RESET}"
    fi
    prev_island="$isl"

    local marker="■"
    local color="$GREEN"
    if (( fractured[$idx] == 1 )); then
      marker="▲"
      color="${YELLOW}${BOLD}"
    fi

    local short_src="${LINES[$idx]}"
    short_src="${short_src#"${short_src%%[![:space:]]*}"}"
    printf "  %s%s[%s] Plate L%02d (%s) -> Island#%d : %s%s\n" \
      "$color" "$pad" "$marker" "$((idx+1))" "${ast_kind[$idx]}" "$isl" "$short_src" "${RESET}"
  done
}

# Compilation loop: scan plates, build strain on syntax errors, and reshape AST on quake.
PASS=1
MAX_PASSES=3
TOTAL_FAULTS=0

printf "%s%sTECTONIC COMPILER INITIALIZED (%d plates)%s\n\n" "${BOLD}${MAGENTA}" "" "$NUM_LINES" "${RESET}"

while (( PASS <= MAX_PASSES )); do
  pass_faults=0
  printf "%s--- Tectonic Scan #%d ---%s\n" "${BOLD}" "$PASS" "${RESET}"

  for (( i=0; i<NUM_LINES; i++ )); do
    IFS='|' read -r node_type status_msg < <(check_line_syntax "${LINES[$i]}")
    ast_kind[$i]="$node_type"

    if [[ "$status_msg" == "OK" ]]; then
      printf "  Plate L%02d [%s%-11s%s] drift=%+d  %s\n" \
        "$((i+1))" "$GREEN" "$node_type" "$RESET" "${drift[$i]}" "${LINES[$i]}"
    else
      ((pass_faults++))
      ((TOTAL_FAULTS++))
      ((stress[i]++))
      local mag
      mag=$(awk -v s="${stress[i]}" -v p="$PASS" 'BEGIN { printf "%.1f", 2.8 + s * 1.1 + p * 0.4 }')
      printf "  Plate L%02d [%s%-11s%s] %s (%s) — strain=%d\n" \
        "$((i+1))" "$RED" "$node_type" "$RESET" "$status_msg" "${LINES[$i]}" "${stress[i]}"
      trigger_earthquake "$i" "$mag"
    fi
  done

  render_island_ast "$PASS"

  # Stop early if all plates stabilize without syntax faults.
  (( pass_faults == 0 )) && break
  ((PASS++))
  sleep 0.25
done

# Count distinct islands in the final reshaped AST chain.
declare -A unique_islands=()
for isl in "${island[@]}"; do
  unique_islands["$isl"]=1
done

printf "\n%s%sCompilation complete: %d fault event(s), %d island(s) in final AST chain.%s\n" \
  "${BOLD}${CYAN}" "" "$TOTAL_FAULTS" "${#unique_islands[@]}" "${RESET}"
(( TOTAL_FAULTS > 0 )) && exit 1 || exit 0
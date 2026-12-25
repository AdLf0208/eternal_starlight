#!/usr/bin/env bash
# In-game check for Eternal Starlight: the Starlight dimension exists,
# is enterable and generates the slice's fifteen biomes.
#
# The mod is a flat `.hmod` the launcher compiles into the game, so GAME must
# name a game the launcher built with it:
#   ports/tools/gh-slice.sh prepare (hosted) eternal_starlight
# and then `ports/tools/gh-slice.sh (hosted) eternal_starlight`. CONTROL_GAME is
# an unmodified game of the same build; without it the control leg is skipped and
# the run says so.
#
# Leg A (the modded game):
#   0. `/datapack list` names the carried world data pack
#      (`mod/eternal_starlight:assets/eternal_starlight/datapack`): a native
#      package's own `data/` is passive content, so the level's noise settings,
#      material rule and biomes reach the worldgen registry only through
#      `Hooks::add_pack_finders`;
#   1. `/execute in eternal_starlight:starlight run …` answers: the dimension is
#      registered (it is not a vanilla level) **and its generator found the
#      noise settings** — without the pack the level refuses to open with
#      `invalid generator resources: … unknown noise settings
#      eternal_starlight:starlight`;
#   2. the player teleported into the level reads `state.dimension` as
#      `eternal_starlight:starlight`;
#   3. a column of the generated terrain holds the mod's own blocks: the
#      starlit sea at the origin cell (its 12 rows took the origin over from
#      the icy sea: measured, notes.md), its top dusted gravel inside 30±8
#      with sea water above it, grimstone below (the material rule's
#      dusted-gravel condition comes first in both surface sequences); and
#      for a grim shore, a starlight taiga, a scarlet forest, an umbral
#      plains, a starlit sky, an icy sea, a warm shore, a spiral kelp
#      forest and a lucent mycelium isle found through the readout itself,
#      their columns: the grim shore
#      top is the default block
#      inside 61±12, because the material rule's
#      `not biome_is(grim_shore, solaris_isles)` skips the whole surface
#      section for it, the taiga, scarlet forest and umbral plains tops are
#      the default branch's nightfall dirt inside 75±20, 70±18 and 60±8, and
#      the starlit sky top is nightfall dirt at exactly y=64 (its biome_data
#      variance is 0); the icy sea's top is the wet branch's nightfall grass
#      inside 30±8 with water above; the warm shore's top is twilight sand
#      inside 61±5 (the material rule's twilight-sand branch, not gated by
#      water); the spiral kelp forest's top is dusted gravel inside 25±8
#      with water above (the same dusted-gravel branch as the origin); the
#      lucent mycelium isle hits the default branch (nightfall dirt dry, inside
#      65±10, air above, grimstone below); and the starlight permafrost forest
#      is the rule's permafrost branch: the default branch on its top layers
#      (nightfall dirt dry, inside 90±40, air above), eternal ice under them
#      and haze ice over the 0..=8 floor;
#   4. `/eternal_starlight status` (a native command, so it is sent through chat)
#      names the dimension, `15 biomes`, the starlit sea at the origin, the
#      probed biomes at their cells and a biome id from the slice at a
#      distant position;
#   5. every carried block is exercised: the dark swamp column proves the rule's
#      mud bands and voidstone floor, the three blocks no column names (the two
#      mining drops and the swamp's wet grass) are placed and read back, and an
#      id the package does not carry is refused (the differential).
#   6. the ore stage: the carried placed features place their ores in the
#      generated terrain; the census (server-side `/fill … air replace`,
#      an Overworld control, a live `/place feature`) asserts at least one
#      dimslag and one glowing grimstone, and the permafrost snow census
#      asserts freeze_top_layer ran.
# Leg B (the unmodified game): step 1 is refused and the `status` command is
#   unknown, so every Leg A answer is the mod's and not the engine's.
#
# SELFTEST=1 reruns Leg B's first assertion inverted — the control game must
# accept the dimension — which must fail: that proves the assertion is not
# vacuous. The failure is the expected result, its FAIL line carries
# "(selftest, must fail)" (the marker the hosted workflow reads to accept
# EXIT:1), and the run says so.
set -euo pipefail
EXIT_STATUS=1
cleanup() {
    local status=$?
    [ -n "${SOCK:-}" ] && rm -f "$SOCK"
    [ -n "${SOCK_BASE:-}" ] && rm -f "$SOCK_BASE".*
    echo "EXIT:$status"
    exit "$status"
}
trap cleanup EXIT
trap 'echo "FAILED at line $LINENO: $BASH_COMMAND" >&2' ERR

CLONE=${CLONE:-$PWD}
PORT=${PORT:-$CLONE}
SHARED=$CLONE/ports/_shared/bin/horizon-ee172b7
CTL=${CTL:-$SHARED/horizon-ctl}
GAME=${GAME:-}
CONTROL_GAME=${CONTROL_GAME:-}
RES=${RES:-${HORIZON_RES:-/home/adlf/Desktop/horizon/.local/horizon-client/26.4.1}}
SOCK=${SOCK:-/tmp/opencode/eternal-starlight-e2e.sock}
SELFTEST=${SELFTEST:-0}
# The hosted pipeline's adapted workflow sets REGFILTER_SELFTEST=1 for the
# inverted leg (measured 2026-12-16, run 49664209326: the leg ran with
# SELFTEST unset and passed vacuously). Honor it when SELFTEST is unset.
if [ "$SELFTEST" = 0 ] && [ -n "${REGFILTER_SELFTEST:-}" ]; then
    SELFTEST=$REGFILTER_SELFTEST
fi
DIM=eternal_starlight:starlight
PACK=mod/eternal_starlight:assets/eternal_starlight/datapack

[ -x "$CTL" ] || { echo "missing binary: $CTL" >&2; exit 1; }
[ -n "$GAME" ] || {
    echo "missing binary: GAME is unset. The mod is a launcher-built .hmod: name the" >&2
    echo "horizon-client the launcher produced with it (notes.md, 'In-game')." >&2
    exit 1
}
[ -x "$GAME" ] || { echo "missing binary: $GAME" >&2; exit 1; }
[ -d "$RES/assets" ] || { echo "missing prepared resources: $RES" >&2; exit 1; }

SCRATCH=$(mktemp -d "${E2E_TMP:-/tmp/opencode}"/eternal-starlight-home.XXXXXX)
export HORIZON_LAUNCHER_HOME=$SCRATCH/launcher
export XDG_DATA_HOME=$SCRATCH/data
export XDG_CONFIG_HOME=$SCRATCH/config
export HORIZON_NO_AUDIO=1
mkdir -p "$(dirname "$SOCK")"
# Unix socket paths are limited to ~107 bytes, and each leg appends ".<world>"
# to the base: a hosted runner's scratch directory is long
# ("/home/runner/actions-runner/_work/_temp/e2e-root/…", 15 bytes more than
# GitHub-hosted's), which pushed the selftest legs over the limit (run
# 50422124360: "108 bytes is too long for a Unix socket path"). Keep the
# basename short; only the directory the pipeline chose is kept.
SOCK_BASE="$(dirname "$SOCK")/es-e2e.sock"
rm -f "$SOCK" "$SOCK_BASE"
cd "$SCRATCH"

ctl() { "$CTL" --socket "$SOCK" "$@"; }
say() { echo "== $* =="; }
fail() {
    echo "FAIL: $*" >&2
    # The game's own log is where the pin reports a dropped recipe or tag; the
    # hosted workflow exports only the harness's output, so print its tail here.
    echo "--- game log tail ---" >&2
    if [ -x "$CTL" ]; then
        timeout 10 "$CTL" --socket "$SOCK" logs --lines 60 >&2 2>&1 || true
    fi
    for f in "$SCRATCH"/logs/latest.log "$XDG_DATA_HOME"/horizon/logs/latest.log "$SCRATCH"/horizon/logs/latest.log; do
        if [ -f "$f" ]; then
            tail -60 "$f" >&2
            break
        fi
    done
    exit 1
}

launch() { # game world
    # A socket per leg: `ctl quit` returns before the server thread has released the
    # old one, and the next leg's launch would be refused ("a game is already
    # listening on …") — this cost a run (2026-11-19).
    SOCK="$SOCK_BASE.$2"
    rm -f "$SOCK"
    # --offscreen, not --headless: the owner's screenshot ruling (2026-12-19)
    # needs ctl screenshot in the same leg, and --headless has no GPU ("no
    # display, window or GPU … (no screenshots)"); --offscreen renders without
    # a window (the hosted runner's Xvfb/lavapipe supplies the display).
    ctl launch --game "$1" --world "$2" --seed 20261105 --creative --offscreen \
        --wait --resources "$RES"
}

# The console's answer to `line`, as one line of JSON.
console() { ctl command "$1"; }

# The player's chat answer: native mod commands hear chat, not the console path.
chat() {
    ctl chat "$1"
    ctl wait 2 >/dev/null
    ctl messages 20 | jq -r '.chat[]' 2>/dev/null
}

dimension_of() { ctl state | jq -r '.dimension // .server.dimension'; }

# Teleport, then wait until the target chunks are loaded: a far cell can still
# be generating when the column scan starts, and the scan then reads every y as
# none (measured in run 50738120461: the icy sea column read none). The probe is
# a setblock at y=250 - outside every scanned column range (the tallest scan
# starts at 140) - so a successful write proves the chunk is loaded without
# disturbing any column. (`execute if loaded` was tried first and never passed
# under `execute in`: the pin compares the position's dimension with the
# console source's own, measured in run 50742862980.)
tp_and_load() { # x y z
    console "execute in $DIM run tp @s $1 $2 $3" >/dev/null
    ctl wait 5 >/dev/null
    local tries=0 reply got
    while [ "$tries" -lt 30 ]; do
        reply=$(console "execute in $DIM run setblock $1 250 $3 minecraft:stone" 2>&1) || true
        case "$reply" in
            *"Changed the block"*) return 0 ;;
        esac
        # A revisited cell already holds the probe stone: the refusal is the
        # unchanged state, which itself proves the chunk is loaded.
        got=$(ctl block "$1" 250 "$3" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
        [ "$got" = minecraft:stone ] && return 0
        tries=$((tries + 1))
        ctl wait 10 >/dev/null
    done
    fail "the chunks at $1,$3 did not load after 30 waits: $reply"
}

# How many of `block` a box holds, read server-side: `/fill … air replace`
# reports what it replaced (feature writes never reach the client copy `ctl
# block` reads). The box is emptied of that block; use it on probes only.
ore_count() { # x1 y1 z1 x2 y2 z2 block -> how many the fill replaced
    local reply count
    reply=$(console "execute in ${ore_dim:-$DIM} run fill $1 $2 $3 $4 $5 $6 air replace $7" 2>&1) || true
    count=$(sed -n 's/.*Successfully filled \([0-9]*\) block.*/\1/p' <<<"$reply")
    echo "  $7 in ${ore_dim:-$DIM} $1,$2,$3..$4,$5,$6: ${count:-0} ($reply)" >&2
    echo "${count:-0}"
}

# The same census over a whole 128x128 column band centred on x,z, in fill
# commands of at most 32768 blocks (the pin's `commands.fill.toobig` limit),
# summed into CENSUS_TOTAL. A fill the server refused is a loud failure: an
# unloaded chunk would otherwise read as a silent zero.
census() { # x z block y1 y2 -> CENSUS_TOTAL
    local x=$1 z=$2 block=$3 y=$4 y2=$5
    local total=0 reply n top
    while [ "$y" -le "$y2" ]; do
        top=$((y + 1))
        [ "$top" -gt "$y2" ] && top=$y2
        reply=$(console "execute in $DIM run fill $((x - 64)) $y $((z - 64)) $((x + 63)) $top $((z + 63)) air replace $block" 2>&1) || true
        case "$reply" in
            *"Successfully filled"*) ;;
            *"No blocks were filled"*) ;;
            *) fail "the census fill of $block at y $y..$top was refused: $reply" ;;
        esac
        n=$(sed -n 's/.*Successfully filled \([0-9]*\) block.*/\1/p' <<<"$reply")
        total=$((total + ${n:-0}))
        y=$((top + 1))
    done
    CENSUS_TOTAL=$total
}

# Every new ore state must be placed at least once by its carried feature.
# A zero is collected and all censuses run, so one hosted run measures every
# state; the leg fails at the end listing each zero.
CENSUS_FAILURES=()
require_ore() { # x z block y1 y2 where  (block: the mod block, bare name)
    local block="eternal_starlight:$3"
    census "$1" "$2" "$block" "$4" "$5"
    echo "  $block in $6 (y $4..$5): $CENSUS_TOTAL"
    if [ "$CENSUS_TOTAL" -lt 1 ]; then
        CENSUS_FAILURES+=("$block in $6 (y $4..$5)")
    fi
}

# ----------------------------------------------------------------- Leg A
say "modded game: $GAME"
launch "$GAME" starlight-e2e

say "the world data pack is registered"
packs=$(console "datapack list" 2>&1)
echo "$packs"
echo "$packs" | grep -q "$PACK" \
    || fail "the carried data pack $PACK is not enabled: the level's worldgen registry cannot see the noise settings"

dimension_ok=0
# The probe is placed high: the origin column scan below starts at y=100, and a
# block at 0,70,0 would be mistaken for the column's top.
reply=$(console "execute in $DIM run setblock 0 300 0 minecraft:stone" 2>&1)
echo "$reply"
# `.ok` only says the console took the command: an unknown level answers ok too and puts
# "Unknown dimension" in the chat, so the refusal is asserted on the text (twilightforest-e2e
# learned the same).
if ! grep -qi "unknown dimension" <<<"$reply"; then
    dimension_ok=1
fi

console "execute in $DIM run tp @s 0 120 0" >/dev/null
ctl wait 5 >/dev/null
dimension=$(dimension_of)
[ "$dimension" = "$DIM" ] || fail "player is in $dimension, not $DIM"

say "column at 0,x,0 and status readout (the origin cell is the starlit sea with fifteen biomes)"
status_a=$(chat "/eternal_starlight status 0 70 0")
echo "$status_a"
echo "$status_a" | grep -q "$DIM: 15 biomes" || fail "status did not name the dimension and its 15 biomes"
echo "$status_a" | grep -q "is eternal_starlight:starlit_sea" \
    || fail "the origin cell is not the starlit sea: $status_a"

# The origin's column: the starlit sea's floor is below sea level 48, and the
# material rule's dusted-gravel condition comes first in both surface
# sequences (before the water check), so its top is dusted gravel over its own
# 30±8 height row, with the sea's water above, and grimstone is the default
# block below the filler.
top_y=""
top_block=""
for y in $(seq 45 -1 10); do
    block=$(ctl block 0 "$y" 0 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    case "$block" in
        "" | minecraft:air | minecraft:cave_air | minecraft:water) continue ;;
        *) top_y=$y; top_block=$block; break ;;
    esac
done
echo "topmost solid block at 0,0: y=${top_y:-none} block=${top_block:-none}"
[ "$top_block" = eternal_starlight:dusted_gravel ] \
    || fail "the starlit sea top is ${top_block:-none}, not the dusted-gravel branch"
[ "$top_y" -ge 22 ] && [ "$top_y" -le 38 ] \
    || fail "the starlit sea top y=$top_y is outside its biome_data band 30±8"
above=$(ctl block 0 $((top_y + 1)) 0 | jq -r '.block // empty')
[ "$above" = minecraft:water ] \
    || fail "y=$((top_y + 1)) is $above, not the sea water above the starlit sea floor"
found_default=0
for y in $(seq $((top_y - 1)) -1 $((top_y - 8))); do
    block=$(ctl block 0 "$y" 0 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    [ "$block" = eternal_starlight:grimstone ] && found_default=1
done
[ "$found_default" = 1 ] || fail "no grimstone under the starlit sea surface at 0,0: the dimension did not generate"

# The grim shore: the rule's `not biome_is(grim_shore, solaris_isles)` skips the
# whole surface section for it, so its column top is the default block inside
# its own 61±12 band. The starlight taiga, scarlet forest, umbral plains and
# starlit sky: the default branch over their own 75±20, 70±18, 60±8 and 64±0
# bands. The icy sea and warm shore: their own material-rule branches over
# their 30±8 and 61±5 height rows. The spiral kelp forest: the dusted-gravel
# branch over its 25±8 row. Which quart cell wins each one is not pinned here:
# the source's lattice answer is searched through the mod's own readout
# (never a model of it), and the first cell that names a target is used for
# its column.
say "grim shore, starlight taiga, scarlet forest, umbral plains, starlit sky, warm shore, spiral kelp forest, lucent mycelium isle and starlight permafrost forest readouts and columns"
# Each is one of the source's lattice answers (the unit test
# `the_grid_covers_every_slice_biome` proves every slice biome wins cells), but
# which quart cell wins one is not pinned; they are searched through the mod's
# own readout in batches (twelve probes, one wait, one read), never through a
# model of it.
grim_hit=""
icy_hit=""
scarlet_hit=""
umbral_hit=""
taiga_hit=""
starlit_hit=""
warm_hit=""
spiral_hit=""
lucent_hit=""
permafrost_hit=""
probes=0
while [ "$probes" -lt 240 ] && { [ -z "$grim_hit" ] || [ -z "$icy_hit" ] || [ -z "$scarlet_hit" ] || [ -z "$umbral_hit" ] || [ -z "$taiga_hit" ] || [ -z "$starlit_hit" ] || [ -z "$warm_hit" ] || [ -z "$spiral_hit" ] || [ -z "$lucent_hit" ] || [ -z "$permafrost_hit" ]; }; do
    for _ in $(seq 1 12); do
        probes=$((probes + 1))
        # Multiples of 64 blocks are value-noise corners: there the climate is a
        # uniform hash draw, i.e. the same distribution as the lattice, so the
        # probes sample the source's cells uniformly instead of its middle.
        ctl chat "/eternal_starlight status $((64 * ((probes * 37) % 256 - 128))) 70 $((64 * ((probes * 53) % 256 - 128)))" >/dev/null
    done
    ctl wait 20 >/dev/null
    lines=$(ctl messages 60 | jq -r '.chat[]')
    if [ -z "$grim_hit" ]; then
        hit=$(printf '%s\n' "$lines" | grep -m1 'is eternal_starlight:grim_shore' || true)
        if [ -n "$hit" ]; then
            echo "grim shore: $hit"
            grim_hit=$hit
        fi
    fi
    if [ -z "$icy_hit" ]; then
        hit=$(printf '%s\n' "$lines" | grep -m1 'is eternal_starlight:icy_sea' || true)
        if [ -n "$hit" ]; then
            echo "icy sea: $hit"
            icy_hit=$hit
        fi
    fi
    if [ -z "$scarlet_hit" ]; then
        hit=$(printf '%s\n' "$lines" | grep -m1 'is eternal_starlight:scarlet_forest' || true)
        if [ -n "$hit" ]; then
            echo "scarlet forest: $hit"
            scarlet_hit=$hit
        fi
    fi
    if [ -z "$umbral_hit" ]; then
        hit=$(printf '%s\n' "$lines" | grep -m1 'is eternal_starlight:umbral_plains' || true)
        if [ -n "$hit" ]; then
            echo "umbral plains: $hit"
            umbral_hit=$hit
        fi
    fi
    if [ -z "$taiga_hit" ]; then
        hit=$(printf '%s\n' "$lines" | grep -m1 'is eternal_starlight:starlight_taiga' || true)
        if [ -n "$hit" ]; then
            echo "starlight taiga: $hit"
            taiga_hit=$hit
        fi
    fi
    if [ -z "$starlit_hit" ]; then
        hit=$(printf '%s\n' "$lines" | grep -m1 'is eternal_starlight:starlit_sky' || true)
        if [ -n "$hit" ]; then
            echo "starlit sky: $hit"
            starlit_hit=$hit
        fi
    fi
    if [ -z "$warm_hit" ]; then
        hit=$(printf '%s\n' "$lines" | grep -m1 'is eternal_starlight:warm_shore' || true)
        if [ -n "$hit" ]; then
            echo "warm shore: $hit"
            warm_hit=$hit
        fi
    fi
    if [ -z "$spiral_hit" ]; then
        hit=$(printf '%s\n' "$lines" | grep -m1 'is eternal_starlight:spiral_kelp_forest' || true)
        if [ -n "$hit" ]; then
            echo "spiral kelp forest: $hit"
            spiral_hit=$hit
        fi
    fi
    if [ -z "$lucent_hit" ]; then
        hit=$(printf '%s\n' "$lines" | grep -m1 'is eternal_starlight:lucent_mycelium_isle' || true)
        if [ -n "$hit" ]; then
            echo "lucent mycelium isle: $hit"
            lucent_hit=$hit
        fi
    fi
    if [ -z "$permafrost_hit" ]; then
        hit=$(printf '%s\n' "$lines" | grep -m1 'is eternal_starlight:starlight_permafrost_forest' || true)
        if [ -n "$hit" ]; then
            echo "starlight permafrost forest: $hit"
            permafrost_hit=$hit
        fi
    fi
done
for hit in "$grim_hit" "$icy_hit" "$scarlet_hit" "$umbral_hit" "$taiga_hit" "$starlit_hit" "$warm_hit" "$spiral_hit" "$lucent_hit" "$permafrost_hit"; do
    [ -n "$hit" ] || continue
    case "$hit" in
         *"$DIM: 15 biomes"*) ;;
        *) fail "a probed readout does not name fifteen biomes: $hit" ;;
    esac
done
[ -n "$grim_hit" ] || fail "no grim shore among $probes probed cells: its column cannot be proved"
[ -n "$icy_hit" ] || fail "no icy sea among $probes probed cells: its column cannot be proved"
[ -n "$scarlet_hit" ] || fail "no scarlet forest among $probes probed cells: its column cannot be proved"
[ -n "$umbral_hit" ] || fail "no umbral plains among $probes probed cells: its column cannot be proved"
[ -n "$taiga_hit" ] || fail "no starlight taiga among $probes probed cells: its column cannot be proved"
[ -n "$starlit_hit" ] || fail "no starlit sky among $probes probed cells: its column cannot be proved"
[ -n "$warm_hit" ] || fail "no warm shore among $probes probed cells: its column cannot be proved"
[ -n "$spiral_hit" ] || fail "no spiral kelp forest among $probes probed cells: its column cannot be proved"
[ -n "$lucent_hit" ] || fail "no lucent mycelium isle among $probes probed cells: its column cannot be proved"
[ -n "$permafrost_hit" ] || fail "no starlight permafrost forest among $probes probed cells: its column cannot be proved"

cell_x() { printf '%s\n' "$1" | sed -n 's/.*block \(-\{0,1\}[0-9]*\) [0-9-]* \(-\{0,1\}[0-9]*\) (cell.*/\1/p'; }
cell_z() { printf '%s\n' "$1" | sed -n 's/.*block \(-\{0,1\}[0-9]*\) [0-9-]* \(-\{0,1\}[0-9]*\) (cell.*/\2/p'; }

grim_x=$(cell_x "$grim_hit")
grim_z=$(cell_z "$grim_hit")
tp_and_load $grim_x 120 $grim_z
grim_y=""
grim_block=""
for y in $(seq 90 -1 10); do
    block=$(ctl block "$grim_x" "$y" "$grim_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    case "$block" in
        "" | minecraft:air | minecraft:cave_air) continue ;;
        *) grim_y=$y; grim_block=$block; break ;;
    esac
done
echo "topmost solid block at $grim_x,$grim_z: y=${grim_y:-none} block=${grim_block:-none}"
[ "$grim_block" = eternal_starlight:grimstone ] \
    || fail "the grim shore top is ${grim_block:-none}, not the default block (the surface branch must be excluded)"
[ "$grim_y" -ge 49 ] && [ "$grim_y" -le 73 ] \
    || fail "the grim shore top y=$grim_y is outside its biome_data band 61±12"

icy_x=$(cell_x "$icy_hit")
icy_z=$(cell_z "$icy_hit")
tp_and_load $icy_x 120 $icy_z
icy_y=""
icy_block=""
for y in $(seq 45 -1 10); do
    block=$(ctl block "$icy_x" "$y" "$icy_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    case "$block" in
        "" | minecraft:air | minecraft:cave_air | minecraft:water) continue ;;
        *) icy_y=$y; icy_block=$block; break ;;
    esac
done
echo "topmost solid block at $icy_x,$icy_z: y=${icy_y:-none} block=${icy_block:-none}"
[ "$icy_block" = eternal_starlight:nightfall_grass_block ] \
    || fail "the icy sea top is ${icy_block:-none}, not the wet branch's nightfall grass"
[ "$icy_y" -ge 22 ] && [ "$icy_y" -le 38 ] \
    || fail "the icy sea top y=$icy_y is outside its biome_data band 30±8"
above=$(ctl block "$icy_x" $((icy_y + 1)) "$icy_z" | jq -r '.block // empty')
[ "$above" = minecraft:water ] \
    || fail "y=$((icy_y + 1)) is $above, not the sea water above the icy sea floor"

scarlet_x=$(cell_x "$scarlet_hit")
scarlet_z=$(cell_z "$scarlet_hit")
tp_and_load $scarlet_x 120 $scarlet_z
scarlet_y=""
scarlet_block=""
for y in $(seq 120 -1 10); do
    block=$(ctl block "$scarlet_x" "$y" "$scarlet_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    case "$block" in
        "" | minecraft:air | minecraft:cave_air | minecraft:short_grass | minecraft:tall_grass) continue ;;
        *) scarlet_y=$y; scarlet_block=$block; break ;;
    esac
done
echo "topmost solid block at $scarlet_x,$scarlet_z: y=${scarlet_y:-none} block=${scarlet_block:-none}"
[ "$scarlet_block" = eternal_starlight:nightfall_dirt ] \
    || fail "the scarlet forest top is ${scarlet_block:-none}, not the default branch's nightfall dirt"
[ "$scarlet_y" -ge 52 ] && [ "$scarlet_y" -le 88 ] \
    || fail "the scarlet forest top y=$scarlet_y is outside its biome_data band 70±18"
above=$(ctl block "$scarlet_x" $((scarlet_y + 1)) "$scarlet_z" | jq -r '.block // empty')
case "$above" in
    minecraft:air | minecraft:short_grass | minecraft:tall_grass) ;;
    *) fail "y=$((scarlet_y + 1)) is $above, not air above the scarlet forest's dry surface" ;;
esac
found_default=0
for y in $(seq $((scarlet_y - 1)) -1 $((scarlet_y - 8))); do
    block=$(ctl block "$scarlet_x" "$y" "$scarlet_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    [ "$block" = eternal_starlight:grimstone ] && found_default=1
done
[ "$found_default" = 1 ] || fail "no grimstone under the scarlet forest surface at $scarlet_x,$scarlet_z: the dimension did not generate"

umbral_x=$(cell_x "$umbral_hit")
umbral_z=$(cell_z "$umbral_hit")
tp_and_load $umbral_x 120 $umbral_z
umbral_y=""
umbral_block=""
for y in $(seq 120 -1 10); do
    block=$(ctl block "$umbral_x" "$y" "$umbral_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    case "$block" in
        "" | minecraft:air | minecraft:cave_air | minecraft:short_grass | minecraft:tall_grass) continue ;;
        *) umbral_y=$y; umbral_block=$block; break ;;
    esac
done
echo "topmost solid block at $umbral_x,$umbral_z: y=${umbral_y:-none} block=${umbral_block:-none}"
[ "$umbral_block" = eternal_starlight:nightfall_dirt ] \
    || fail "the umbral plains top is ${umbral_block:-none}, not the default branch's nightfall dirt"
[ "$umbral_y" -ge 52 ] && [ "$umbral_y" -le 68 ] \
    || fail "the umbral plains top y=$umbral_y is outside its biome_data band 60±8"
above=$(ctl block "$umbral_x" $((umbral_y + 1)) "$umbral_z" | jq -r '.block // empty')
case "$above" in
    minecraft:air | minecraft:short_grass | minecraft:tall_grass) ;;
    *) fail "y=$((umbral_y + 1)) is $above, not air above the umbral plains' dry surface" ;;
esac
found_default=0
for y in $(seq $((umbral_y - 1)) -1 $((umbral_y - 8))); do
    block=$(ctl block "$umbral_x" "$y" "$umbral_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    [ "$block" = eternal_starlight:grimstone ] && found_default=1
done
[ "$found_default" = 1 ] || fail "no grimstone under the umbral plains surface at $umbral_x,$umbral_z: the dimension did not generate"

taiga_x=$(cell_x "$taiga_hit")
taiga_z=$(cell_z "$taiga_hit")
tp_and_load $taiga_x 120 $taiga_z
taiga_y=""
taiga_block=""
for y in $(seq 120 -1 10); do
    block=$(ctl block "$taiga_x" "$y" "$taiga_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    case "$block" in
        "" | minecraft:air | minecraft:cave_air | minecraft:short_grass | minecraft:tall_grass) continue ;;
        *) taiga_y=$y; taiga_block=$block; break ;;
    esac
done
echo "topmost solid block at $taiga_x,$taiga_z: y=${taiga_y:-none} block=${taiga_block:-none}"
[ "$taiga_block" = eternal_starlight:nightfall_dirt ] \
    || fail "the starlight taiga top is ${taiga_block:-none}, not the default branch's nightfall dirt"
[ "$taiga_y" -ge 55 ] && [ "$taiga_y" -le 95 ] \
    || fail "the starlight taiga top y=$taiga_y is outside its biome_data band 75±20"
above=$(ctl block "$taiga_x" $((taiga_y + 1)) "$taiga_z" | jq -r '.block // empty')
case "$above" in
    minecraft:air | minecraft:short_grass | minecraft:tall_grass) ;;
    *) fail "y=$((taiga_y + 1)) is $above, not air above the taiga's dry surface" ;;
esac

starlit_x=$(cell_x "$starlit_hit")
starlit_z=$(cell_z "$starlit_hit")
tp_and_load $starlit_x 120 $starlit_z
starlit_y=""
starlit_block=""
for y in $(seq 120 -1 10); do
    block=$(ctl block "$starlit_x" "$y" "$starlit_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    case "$block" in
        "" | minecraft:air | minecraft:cave_air | minecraft:short_grass | minecraft:tall_grass) continue ;;
        *) starlit_y=$y; starlit_block=$block; break ;;
    esac
done
echo "topmost solid block at $starlit_x,$starlit_z: y=${starlit_y:-none} block=${starlit_block:-none}"
[ "$starlit_block" = eternal_starlight:nightfall_dirt ] \
    || fail "the starlit sky top is ${starlit_block:-none}, not the default branch's nightfall dirt"
# Its biome_data variance is 0: the top is exactly its height, 64.
[ "$starlit_y" = 64 ] \
    || fail "the starlit sky top y=$starlit_y is not exactly 64 (its variance is 0)"
above=$(ctl block "$starlit_x" $((starlit_y + 1)) "$starlit_z" | jq -r '.block // empty')
[ "$above" = minecraft:air ] \
    || fail "y=$((starlit_y + 1)) is $above, not air above the starlit sky's dry surface"
found_default=0
for y in $(seq $((starlit_y - 1)) -1 $((starlit_y - 8))); do
    block=$(ctl block "$starlit_x" "$y" "$starlit_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    [ "$block" = eternal_starlight:grimstone ] && found_default=1
done
[ "$found_default" = 1 ] || fail "no grimstone under the starlit sky surface at $starlit_x,$starlit_z: the dimension did not generate"

warm_x=$(cell_x "$warm_hit")
warm_z=$(cell_z "$warm_hit")
tp_and_load $warm_x 120 $warm_z
warm_y=""
warm_block=""
for y in $(seq 120 -1 10); do
    block=$(ctl block "$warm_x" "$y" "$warm_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    case "$block" in
        "" | minecraft:air | minecraft:cave_air | minecraft:short_grass | minecraft:tall_grass) continue ;;
        *) warm_y=$y; warm_block=$block; break ;;
    esac
done
echo "topmost solid block at $warm_x,$warm_z: y=${warm_y:-none} block=${warm_block:-none}"
[ "$warm_block" = eternal_starlight:twilight_sand ] \
    || fail "the warm shore top is ${warm_block:-none}, not the twilight-sand branch"
[ "$warm_y" -ge 56 ] && [ "$warm_y" -le 66 ] \
    || fail "the warm shore top y=$warm_y is outside its biome_data band 61±5"
found_default=0
for y in $(seq $((warm_y - 1)) -1 $((warm_y - 8))); do
    block=$(ctl block "$warm_x" "$y" "$warm_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    if [ "$block" = eternal_starlight:grimstone ] || [ "$block" = eternal_starlight:twilight_sand ]; then found_default=1; fi
done
[ "$found_default" = 1 ] || fail "no grimstone or twilight sand under the warm shore surface at $warm_x,$warm_z: the dimension did not generate"

spiral_x=$(cell_x "$spiral_hit")
spiral_z=$(cell_z "$spiral_hit")
tp_and_load $spiral_x 120 $spiral_z
spiral_y=""
spiral_block=""
for y in $(seq 60 -1 10); do
    block=$(ctl block "$spiral_x" "$y" "$spiral_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    case "$block" in
        "" | minecraft:air | minecraft:cave_air | minecraft:water) continue ;;
        *) spiral_y=$y; spiral_block=$block; break ;;
    esac
done
echo "topmost solid block at $spiral_x,$spiral_z: y=${spiral_y:-none} block=${spiral_block:-none}"
[ "$spiral_block" = eternal_starlight:dusted_gravel ] \
    || fail "the spiral kelp forest top is ${spiral_block:-none}, not the dusted-gravel branch"
[ "$spiral_y" -ge 17 ] && [ "$spiral_y" -le 33 ] \
    || fail "the spiral kelp forest top y=$spiral_y is outside its biome_data band 25±8"
above=$(ctl block "$spiral_x" $((spiral_y + 1)) "$spiral_z" | jq -r '.block // empty')
[ "$above" = minecraft:water ] \
    || fail "y=$((spiral_y + 1)) is $above, not the sea water above the spiral kelp forest floor"

lucent_x=$(cell_x "$lucent_hit")
lucent_z=$(cell_z "$lucent_hit")
tp_and_load $lucent_x 120 $lucent_z
lucent_y=""
lucent_block=""
for y in $(seq 120 -1 10); do
    block=$(ctl block "$lucent_x" "$y" "$lucent_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    case "$block" in
        "" | minecraft:air | minecraft:cave_air | minecraft:short_grass | minecraft:tall_grass) continue ;;
        *) lucent_y=$y; lucent_block=$block; break ;;
    esac
done
echo "topmost solid block at $lucent_x,$lucent_z: y=${lucent_y:-none} block=${lucent_block:-none}"
[ "$lucent_block" = eternal_starlight:nightfall_dirt ] \
    || fail "the lucent mycelium isle top is ${lucent_block:-none}, not the default branch's nightfall dirt"
[ "$lucent_y" -ge 55 ] && [ "$lucent_y" -le 75 ] \
    || fail "the lucent mycelium isle top y=$lucent_y is outside its biome_data band 65±10"
above=$(ctl block "$lucent_x" $((lucent_y + 1)) "$lucent_z" | jq -r '.block // empty')
case "$above" in
    minecraft:air | minecraft:short_grass | minecraft:tall_grass) ;;
    *) fail "y=$((lucent_y + 1)) is $above, not air above the lucent mycelium isle's dry surface" ;;
esac
found_default=0
for y in $(seq $((lucent_y - 1)) -1 $((lucent_y - 8))); do
    block=$(ctl block "$lucent_x" "$y" "$lucent_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    [ "$block" = eternal_starlight:grimstone ] && found_default=1
done
[ "$found_default" = 1 ] || fail "no grimstone under the lucent mycelium isle surface at $lucent_x,$lucent_z: the dimension did not generate"

permafrost_x=$(cell_x "$permafrost_hit")
permafrost_z=$(cell_z "$permafrost_hit")
tp_and_load $permafrost_x 140 $permafrost_z
permafrost_y=""
permafrost_block=""
for y in $(seq 140 -1 10); do
    block=$(ctl block "$permafrost_x" "$y" "$permafrost_z" 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    case "$block" in
        "" | minecraft:air | minecraft:cave_air | minecraft:short_grass | minecraft:tall_grass | minecraft:snow) continue ;;
        *) permafrost_y=$y; permafrost_block=$block; break ;;
    esac
done
echo "topmost solid block at $permafrost_x,$permafrost_z: y=${permafrost_y:-none} block=${permafrost_block:-none}"
[ "$permafrost_block" = eternal_starlight:nightfall_dirt ] \
    || fail "the starlight permafrost forest top is ${permafrost_block:-none}, not the default branch's nightfall dirt"
[ "$permafrost_y" -ge 50 ] && [ "$permafrost_y" -le 130 ] \
    || fail "the starlight permafrost forest top y=$permafrost_y is outside its biome_data band 90±40"
above=$(ctl block "$permafrost_x" $((permafrost_y + 1)) "$permafrost_z" | jq -r '.block // empty')
case "$above" in
    minecraft:air | minecraft:short_grass | minecraft:tall_grass | minecraft:snow) ;;
    *) fail "y=$((permafrost_y + 1)) is $above, not air above the permafrost forest's dry surface" ;;
esac
# The rule's permafrost branch, below the surface section: eternal ice for
# every solid block, and haze ice over the absolute 0..=8 floor.
under=$(ctl block "$permafrost_x" $((permafrost_y - 5)) "$permafrost_z" | jq -r '.block // empty')
[ "$under" = eternal_starlight:eternal_ice ] \
    || fail "y=$((permafrost_y - 5)) is ${under:-none}, not the permafrost branch's eternal ice under the filler"
floor=$(ctl block "$permafrost_x" 4 "$permafrost_z" | jq -r '.block // empty')
[ "$floor" = eternal_starlight:haze_ice ] \
    || fail "y=4 is ${floor:-none}, not the permafrost branch's haze ice over the 0..=8 floor"
# freeze_top_layer is named by every carried biome and this one's temperature
# is -0.3, so snow must sit on its surface: a fail-capable witness of the biome
# feature stage and of MOTION_BLOCKING seeing the mod's blocks (before 0.2.17
# the mod's blocks were outside vanilla's motion-blocking heightmap tags and
# this measured 0).
snow=$(ore_count "$permafrost_x" $((permafrost_y + 1)) "$permafrost_z" $((permafrost_x + 15)) $((permafrost_y + 10)) $((permafrost_z + 15)) minecraft:snow)
echo "permafrost surface snow: $snow (freeze_top_layer)"
[ "$snow" -ge 1 ] || fail "freeze_top_layer placed no snow in the permafrost forest (temperature -0.3): the biome feature stage or the MOTION_BLOCKING heightmap is not seeing the mod's blocks"

# Every carried block is exercised. Ten of the seventeen are read from the
# generated columns above (grimstone, nightfall dirt and grass, mud and its
# packed band, voidstone, twilight sand, dusted gravel, eternal ice, haze ice).
# The dark swamp column proves the rule's bands, its voidstone floor and its wet
# grass; the seven blocks no column names - the two mining drops, the swamp's
# wet fantasy grass and the ore stage's four ores (dimslag, glowing grimstone,
# glowing nightfall mud, glowing voidstone) - are placed and read back; and an
# id the package does not carry is refused, the differential that keeps those
# reads meaningful.
say "dark swamp column at 4000,-4000: the mud bands and the voidstone floor"
console "execute in $DIM run tp @s 4000 120 -4000" >/dev/null
ctl wait 5 >/dev/null
swamp_y=""
swamp_block=""
for y in $(seq 120 -1 10); do
    block=$(ctl block 4000 "$y" -4000 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    case "$block" in
        "" | minecraft:air | minecraft:cave_air | minecraft:short_grass | minecraft:tall_grass) continue ;;
        *) swamp_y=$y; swamp_block=$block; break ;;
    esac
done
echo "topmost solid block at 4000,-4000: y=${swamp_y:-none} block=${swamp_block:-none}"
[ "$swamp_block" = eternal_starlight:nightfall_mud ] \
    || fail "the dark swamp top is ${swamp_block:-none}, not the default branch's nightfall mud"
[ "$swamp_y" -ge 56 ] && [ "$swamp_y" -le 66 ] \
    || fail "the dark swamp top y=$swamp_y is outside its biome_data band 61±5"
# The rule's two random bands (22..30 packed, 32..40 mud) are carried at their
# midpoints (packed <= 26, mud <= 40) and the voidstone floor is absolute 0..8:
# a majority per band, because the cave carver cuts holes in any single block.
band() { # y0 y1 want -> matching count
    local y got n=0
    for y in $(seq "$1" "$2"); do
        got=$(ctl block 4000 "$y" -4000 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
        [ "$got" = "$3" ] && n=$((n + 1))
    done
    echo "$n"
}
packed=$(band 9 26 eternal_starlight:packed_nightfall_mud)
mud=$(band 27 40 eternal_starlight:nightfall_mud)
floor_band=$(band 0 8 eternal_starlight:voidstone)
deep=$(band 41 50 eternal_starlight:grimstone)
echo "dark swamp bands: packed 22..30 -> $packed/18, mud 32..40 -> $mud/14, voidstone floor -> $floor_band/9, grimstone above -> $deep/10"
[ "$packed" -ge 12 ] || fail "the packed-mud band is weak: $packed/18 at y 9..26"
[ "$mud" -ge 9 ] || fail "the mud band is weak: $mud/14 at y 27..40"
[ "$floor_band" -ge 6 ] || fail "the voidstone floor is weak: $floor_band/9 at y 0..8"
[ "$deep" -ge 7 ] || fail "the column above the mud band is not grimstone: $deep/10 at y 41..50"

say "the carried blocks no column names are placed and read back (and an uncarried id is refused)"
# A support block under the probe cell: dimslag's template is gravel (a falling
# block), so without it dimslag falls out of the cell before the readback.
console "execute in $DIM run setblock 4002 199 -4000 eternal_starlight:grimstone" >/dev/null
ctl wait 2 >/dev/null
for id in cobbled_grimstone cobbled_voidstone fantasy_grass_block dimslag glowing_grimstone glowing_nightfall_mud glowing_voidstone; do
    reply=$(console "execute in $DIM run setblock 4002 200 -4000 eternal_starlight:$id" 2>&1) || true
    ctl wait 2 >/dev/null
    got=$(ctl block 4002 200 -4000 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
    [ "$got" = "eternal_starlight:$id" ] \
        || fail "eternal_starlight:$id was set but reads back as ${got:-none}: $reply"
    echo "placed and read back eternal_starlight:$id"
done
console "execute in $DIM run setblock 4002 200 -4000 eternal_starlight:fantasy_grass_block" >/dev/null
ctl wait 2 >/dev/null
reply=$(console "execute in $DIM run setblock 4002 200 -4000 eternal_starlight:not_a_block" 2>&1) || true
ctl wait 2 >/dev/null
echo "uncarried id reply: $reply"
got=$(ctl block 4002 200 -4000 2>/dev/null | jq -r '.block // empty' 2>/dev/null || true)
[ "$got" = eternal_starlight:fantasy_grass_block ] \
    || fail "an uncarried block id was accepted: 4002,200,-4000 is now ${got:-none}"

# The ore stage: the carried placed features run during chunk generation, so
# their ores appear in the generated terrain. Feature writes are not sent to
# the client's chunk copy (the window's `ctl block` reads it), so the census is
# server-side: `/fill … air replace <ore>` reports how many blocks it replaced.
# The Overworld control separates "the census is broken" from "the ore stage
# does not run". The assertions are fail-capable: before 0.2.17 the mod's
# blocks were outside vanilla's motion-blocking heightmap tags, so
# OCEAN_FLOOR read 27 where the surface is 64 and OreFeature's floor precheck
# skipped every attempt above it (measured: 0 ores, 0 freeze snow; the same
# probe ore at y -64..-40 placed 142 blocks and a geode placed 891 amethyst).
say "the ore stage: the carried placed features place their ores in generated terrain"
ore_dim=${ore_dim:-$DIM}
# The control: the Overworld's own generator places ores, so a zero there
# would mean the census (not the ore stage) is what is broken. Iron ore over
# a deep box: coal is rare below y=0, iron is not.
# At pin ee172b7 (26.4.1) `execute in` a level does not load its chunks
# (measured, run 51697500090: "That position is not loaded"): teleport the
# player into the Overworld probe column to generate it, then return to the
# Starlight dimension before the censuses that run here.
console "execute in minecraft:overworld run tp @s 8 100 8" >/dev/null
ctl wait 10 >/dev/null
ore_dim=minecraft:overworld
overworld_ore=$(ore_count 0 -64 0 15 40 15 minecraft:iron_ore)
ore_dim=$DIM
console "execute in $DIM run tp @s 4000 120 -4000" >/dev/null
ctl wait 5 >/dev/null
dimslag=$(( $(ore_count 4000 0 -4000 4063 27 -3985 eternal_starlight:dimslag) + $(ore_count 4000 28 -4000 4063 55 -3985 eternal_starlight:dimslag) ))
# The engine diagnostic: a vanilla ore over its own target places here too.
console "execute in $DIM run fill 4000 35 -4000 4010 45 -3990 minecraft:stone" >/dev/null
ctl wait 2 >/dev/null
coal_reply=$(console "execute in $DIM run place feature minecraft:ore_coal 4005 40 -3995" 2>&1) || true
ctl wait 2 >/dev/null
coal=$(ore_count 4000 35 -4000 4010 45 -3990 minecraft:coal_ore)
echo "vanilla ore_coal reply: $coal_reply"
# The differential: an uncarried feature id is refused by the command's registry.
reply=$(console "execute in $DIM run place feature eternal_starlight:not_carried_ore 4005 40 -3995" 2>&1) || true
echo "uncarried feature reply: $reply"
grep -q "Can't find element" <<<"$reply" \
    || fail "an uncarried feature id was not refused by the command's registry: $reply"
echo "the uncarried feature id was refused"
[ "$overworld_ore" -ge 1 ] || fail "the census found no iron ore in the Overworld: the census itself is broken"
echo "ore census: dimslag=$dimslag; Overworld iron=$overworld_ore; /place feature coal=$coal"
[ "$dimslag" -ge 1 ] || fail "no dimslag ore placed in four dark-swamp chunk columns: the ore stage's biome features did not run (or the mod's blocks are outside the motion heightmap tags)"

# Every ore state the nine newly-carried configured features write: one census
# per state, in a column band where its target exists. The dark swamp column has
# grimstone (below its surface), the voidstone floor, the mud band and the
# packed-mud band; the permafrost forest has eternal ice and haze ice. The
# census is server-side `/fill … air replace` over a 128x128 box (the 4-chunk
# style of the dimslag probe above, widened so a sparse ore is not a coin flip).
say "every new ore state is placed in generated terrain (dark swamp box)"
for ore in grimstone_deepsilver_ore grimstone_malarite_ore grimstone_redstone_ore grimstone_saltpeter_ore grimstone_starcore_ore grimstone_starlit_diamond_ore; do
    require_ore 4000 -4000 "$ore" 40 68 "the dark swamp grimstone band"
done
for ore in voidstone_deepsilver_ore voidstone_malarite_ore voidstone_redstone_ore voidstone_saltpeter_ore voidstone_starcore_ore voidstone_starlit_diamond_ore; do
    require_ore 4000 -4000 "$ore" -6 12 "the dark swamp voidstone floor"
done
for ore in nightfall_mud_deepsilver_ore nightfall_mud_malarite_ore; do
    require_ore 4000 -4000 "$ore" 27 41 "the dark swamp mud band"
done
for ore in packed_nightfall_mud_deepsilver_ore packed_nightfall_mud_malarite_ore; do
    require_ore 4000 -4000 "$ore" 9 27 "the dark swamp packed-mud band"
done
# The 0.2.16 census measured these two as 0 even with the stage running: a
# wider box and the exact target band are the differential.
require_ore 4000 -4000 glowing_nightfall_mud 27 41 "the dark swamp mud band"
require_ore 4000 -4000 glowing_voidstone -6 12 "the dark swamp voidstone floor"

say "every new ore state is placed in generated terrain (permafrost forest box)"
tp_and_load $permafrost_x 140 $permafrost_z
for ore in eternal_ice_deepsilver_ore eternal_ice_redstone_ore eternal_ice_saltpeter_ore eternal_ice_starcore_ore eternal_ice_starlit_diamond_ore; do
    require_ore "$permafrost_x" "$permafrost_z" "$ore" 9 60 "the permafrost eternal-ice body"
done
for ore in haze_ice_deepsilver_ore haze_ice_redstone_ore haze_ice_saltpeter_ore haze_ice_starcore_ore haze_ice_starlit_diamond_ore; do
    require_ore "$permafrost_x" "$permafrost_z" "$ore" -40 12 "the permafrost haze-ice floor"
done
[ "${#CENSUS_FAILURES[@]}" -eq 0 ] \
    || fail "no ore placed for: ${CENSUS_FAILURES[*]}"

say "the ore loot drops the jar's items (the resource without silk touch, the block with one)"
# `/loot … mine <pos>` runs the block's own carried table: without a tool the
# jar's resource child drops (with its count range and functions), with a
# silk-touch tool the block itself. A vanilla block is the control that the
# loot command itself works.
LOOT_POS="4002 199 -4000"
# The probes read a loaded chunk: the census above ended in the permafrost
# forest, so come back to the dark swamp first (an unloaded position answers
# "That position is not loaded" and every probe would read 0).
console "execute in $DIM run tp @s 4000 120 -4000" >/dev/null
ctl wait 5 >/dev/null
loot_count() { # item -> how many the player's inventory holds
    ctl inventory | jq -r --arg i "$1" '.counts[$i] // 0'
}
loot_probe() { # block item min max
    local block=$1 item=$2 min=$3 max=$4 got block_got reply placed
    placed=$(console "execute in $DIM run setblock $LOOT_POS eternal_starlight:$block" 2>&1) || true
    case "$placed" in
        *"Changed the block"*) ;;
        *) fail "the loot probe could not place $block at $LOOT_POS: $placed" ;;
    esac
    ctl wait 2 >/dev/null
    console "clear @a" >/dev/null
    ctl wait 1 >/dev/null
    reply=$(console "execute in $DIM run loot give @a mine $LOOT_POS" 2>&1) || true
    ctl wait 2 >/dev/null
    echo "loot $block (no tool): $reply"
    got=$(loot_count "$item")
    block_got=$(loot_count "eternal_starlight:$block")
    [ "$got" -ge "$min" ] && [ "$got" -le "$max" ] \
        || fail "looting $block gave $got of $item, not $min..$max"
    [ "$block_got" -eq 0 ] \
        || fail "looting $block without silk touch also dropped the block itself ($block_got)"
    echo "  $block -> $item x$got (the block itself: $block_got)"
}
loot_probe grimstone_deepsilver_ore eternal_starlight:raw_deepsilver 1 1
loot_probe grimstone_malarite_ore eternal_starlight:malarite 3 4
loot_probe grimstone_saltpeter_ore eternal_starlight:saltpeter_powder 1 2
loot_probe grimstone_starcore_ore eternal_starlight:starcore 1 2
loot_probe grimstone_starlit_diamond_ore eternal_starlight:starlit_diamond 1 1
loot_probe grimstone_redstone_ore minecraft:redstone 2 6
console "execute in $DIM run setblock $LOOT_POS minecraft:stone" >/dev/null
ctl wait 2 >/dev/null
console "clear @a" >/dev/null
ctl wait 1 >/dev/null
reply=$(console "execute in $DIM run loot give @a mine $LOOT_POS" 2>&1) || true
ctl wait 2 >/dev/null
echo "loot minecraft:stone (control): $reply"
stone=$(loot_count minecraft:cobblestone)
[ "$stone" -eq 1 ] || fail "the loot control (vanilla stone) gave $stone cobblestone, not 1: the loot leg is broken"
# The silk-touch alternative: with a silk-touch tool named as the loot's tool
# the block itself drops, and the resource does not.
console "execute in $DIM run setblock $LOOT_POS eternal_starlight:grimstone_deepsilver_ore" >/dev/null
ctl wait 2 >/dev/null
console "clear @a" >/dev/null
ctl wait 1 >/dev/null
reply=$(console "execute in $DIM run loot give @a mine $LOOT_POS diamond_pickaxe[enchantments={silk_touch:1}]" 2>&1) || true
ctl wait 2 >/dev/null
echo "loot grimstone_deepsilver_ore (silk touch): $reply"
silk_block=$(loot_count eternal_starlight:grimstone_deepsilver_ore)
silk_item=$(loot_count eternal_starlight:raw_deepsilver)
[ "$silk_block" -eq 1 ] || fail "a silk-touch tool looted $silk_block of the ore block, not 1"
[ "$silk_item" -eq 0 ] || fail "a silk-touch tool also dropped $silk_item raw deepsilver"
echo "  silk touch -> grimstone_deepsilver_ore x$silk_block (raw_deepsilver $silk_item)"

say "the bonus loot drops the jar's secondary items (fortune 3 makes table_bonus certain)"
# dimslag: table_bonus [0.15, 0.25, 0.5, 1.0] indexed by fortune, so fortune 3 is
# 1.0; its alternatives then picks the 5% oxidized golem steel nugget or the
# deepsilver nugget. dusted_gravel: table_bonus [0.1, 0.14285715, 0.25, 1.0],
# fortune 3 -> the dusted shard. Both are falling blocks: a support block below
# keeps them in the cell. With the items absent (the 0.2.19 package) the tables
# are pruned to the block drop and these assertions fail - that is the
# forced-failure run.
console "execute in $DIM run setblock 4002 198 -4000 minecraft:grimstone" >/dev/null
ctl wait 1 >/dev/null
bonus_probe() { # block item...
    local block=$1
    shift
    local placed reply item got total=0 block_got
    console "clear @a" >/dev/null
    ctl wait 1 >/dev/null
    placed=$(console "execute in $DIM run setblock $LOOT_POS eternal_starlight:$block" 2>&1) || true
    case "$placed" in
        *"Changed the block"*) ;;
        *) fail "the bonus probe could not place $block at $LOOT_POS: $placed" ;;
    esac
    reply=$(console "execute in $DIM run loot give @a mine $LOOT_POS diamond_pickaxe[enchantments={fortune:3}]" 2>&1) || true
    ctl wait 2 >/dev/null
    echo "loot $block (fortune 3): $reply"
    for item in "$@"; do
        got=$(loot_count "eternal_starlight:$item")
        echo "  $block -> $item x$got"
        total=$((total + got))
    done
    block_got=$(loot_count "eternal_starlight:$block")
    [ "$total" -eq 1 ] || fail "fortune 3 on $block gave $total bonus item(s) ($*), not 1: the bonus branches are pruned or the table_bonus did not pass"
    [ "$block_got" -eq 0 ] || fail "fortune 3 on $block also dropped the block itself ($block_got)"
}
bonus_probe dimslag deepsilver_nugget oxidized_golem_steel_nugget
bonus_probe dusted_gravel dusted_shard

say "the ores' experience drops are the jar's (a block part answers each ore's range)"
# The engine's fallback samples by the block's own name and knows only vanilla
# ids, so a mod ore drops no experience at all (the red run measures it). One
# block part answers the jar's UniformInt per ore. The probe reads the player's
# experience total in survival, so the orbs are collected and counted. Every
# step quotes its reply: a silent failure inside a function would otherwise end
# the log at this banner (set -e without errtrace).
echo "  platform: $(console "execute in $DIM run fill 3998 119 -4002 4004 119 -3998 minecraft:stone" 2>&1 || true)"
echo "  teleport: $(console "execute in $DIM run tp @s 4000 120 -4000" 2>&1 || true)"
ctl wait 5 >/dev/null || true
echo "  gamemode: $(console "gamemode survival @a" 2>&1 || true)"
echo "  tool: $(console "item replace entity @s hotbar.0 with diamond_pickaxe" 2>&1 || true)"
echo "  select: $(ctl select 1 2>&1 || true)"
XP_FAILURES=()
PROBE_X=4002
PROBE_Z=-4000
xp_probe() { # id min max
    local id=$1 min=$2 max=$3 x=$PROBE_X y=120 z=$PROBE_Z reply before after gained
    # Stay within reach (4.5 blocks) of the player at 4000 120 -4000: two
    # columns either side, two rows.
    if [ "$PROBE_X" = 4002 ]; then
        PROBE_X=3998
    else
        PROBE_X=4002
        PROBE_Z=$((z - 2))
    fi
    reply=$(console "execute in $DIM run setblock $x $y $z $id" 2>&1) || true
    case "$reply" in
        *"Changed the block"*) ;;
        *) fail "the experience probe could not place $id at $x $y $z: $reply" ;;
    esac
    # Orbs still flying from the previous probe would land in this window.
    console "kill @e[type=minecraft:experience_orb]" >/dev/null 2>&1 || true
    ctl wait 2 >/dev/null || true
    before=$(ctl state | jq -r '.player.xp.total // 0' 2>/dev/null) || before=0
    reply=$(ctl break $x $y $z 2>&1) || true
    echo "  break $id: $reply"
    ctl wait 40 >/dev/null || true
    after=$(ctl state | jq -r '.player.xp.total // 0' 2>/dev/null) || after=0
    gained=$((after - before))
    echo "  $id -> experience +$gained (the jar samples $min..$max)"
    if [ "$gained" -lt "$min" ] || [ "$gained" -gt "$max" ]; then
        XP_FAILURES+=("$id gave $gained, not $min..$max")
    fi
}
# The vanilla control first (stone: no experience), then a plain-Block ore (the
# jar gives none although its template is an ore), then the two sampled families.
xp_probe minecraft:stone 0 0
xp_probe eternal_starlight:grimstone_deepsilver_ore 0 0
xp_probe eternal_starlight:grimstone_redstone_ore 1 5
xp_probe eternal_starlight:grimstone_starlit_diamond_ore 3 7
console "gamemode creative @a" >/dev/null 2>&1 || true
ctl wait 2 >/dev/null || true
[ "${#XP_FAILURES[@]}" -eq 0 ] \
    || fail "the ores' experience is not the jar's: ${XP_FAILURES[*]}"

say "the jar's other vanilla block tags: memberships, and the behaviours they drive"
# The tags are carried like the mining tags. The level's survival rules read
# the game's own block tags, so `execute if block <pos> #tag` reads exactly the
# table they read: each carried tag gets one carried member (Test passed) and
# grimstone, in none of them (Test failed). Everything is built on the
# experience platform (3998..4004, 119, -4002..-3998), the area this run has
# already written to; every setup reply is echoed or checked so a silent
# refusal cannot hide the log at one.
console "execute in $DIM run tp @s 4000 120 -4000" >/dev/null || true
ctl wait 3 >/dev/null
place() { # x y z block
    local reply
    console "execute in $DIM run setblock $1 $2 $3 minecraft:air" >/dev/null 2>&1 || true
    reply=$(console "execute in $DIM run setblock $1 $2 $3 $4" 2>&1) || true
    case "$reply" in
        *"Changed the block"*) ;;
        *) fail "could not place $4 at $1,$2,$3: $reply" ;;
    esac
}
# A write that must notify a dependent block: no air pre-step (that update would
# pop the plant before its base is written).
replace() { # x y z block
    local reply
    reply=$(console "execute in $DIM run setblock $1 $2 $3 $4" 2>&1) || true
    case "$reply" in
        *"Changed the block"*) ;;
        *) fail "could not replace $4 at $1,$2,$3: $reply" ;;
    esac
}
tag_probe() { # tag block want(yes|no)
    local tag=$1 block=$2 want=$3 reply got
    place 4002 120 -4000 "$block"
    reply=$(console "execute in $DIM if block 4002 120 -4000 #minecraft:$tag" 2>&1) || true
    if grep -q 'Test passed' <<<"$reply"; then got=yes; else got=no; fi
    echo "  $block in #$tag: $got (want $want)"
    [ "$got" = "$want" ] || fail "$block is $got in #minecraft:$tag, not $want: $reply"
}
for tag in dirt sand animals_spawnable_on smelts_to_glass mushroom_grow_block mangrove_logs_can_grow_through mangrove_roots_can_grow_through beacon_base_blocks; do
    tag_probe "$tag" eternal_starlight:grimstone no
done
tag_probe dirt eternal_starlight:nightfall_grass_block yes
tag_probe sand eternal_starlight:twilight_sand yes
tag_probe animals_spawnable_on eternal_starlight:nightfall_mud yes
tag_probe smelts_to_glass eternal_starlight:twilight_sand yes
tag_probe mushroom_grow_block eternal_starlight:nightfall_grass_block yes
tag_probe mangrove_logs_can_grow_through eternal_starlight:nightfall_mud yes
tag_probe mangrove_roots_can_grow_through eternal_starlight:fantasy_grass_block yes
tag_probe beacon_base_blocks eternal_starlight:deepsilver_block yes
tag_probe beacon_base_blocks eternal_starlight:starcore_block yes
# The derived tags the survival rules actually read (dirt through
# substrate_overworld, sand through supports_cactus).
tag_probe supports_sugar_cane eternal_starlight:nightfall_grass_block yes
tag_probe supports_cactus eternal_starlight:twilight_sand yes

# The behaviours behind #dirt and #sand: a sugar cane survives and grows on a
# #dirt block (read through #substrate_overworld -> #supports_sugar_cane) and
# pops when its base becomes grimstone; a cactus survives on twilight_sand
# (#supports_cactus -> #sand) and pops when its base leaves the tag. The base
# comes first: a setblock runs the new block's own shape update, so a plant
# placed before its ground is removed at once; a later base write is the
# neighbour update that re-runs the check. The water beside the cane is walled
# in so it cannot flow away. A vanilla-dirt control separates "the mod's tag
# does not reach the survival table" from "the probe is wrong".
say "sugar cane on #dirt and cactus on #sand survive; the grimstone differential pops each"
place 4002 121 -4002 minecraft:stone
place 4001 121 -4002 minecraft:stone
place 4001 120 -4001 minecraft:stone
place 4001 120 -4003 minecraft:stone
place 4002 120 -4002 minecraft:stone
cane_leg() { # base_block label
    place 4000 120 -4002 "$2"
    place 4001 120 -4002 minecraft:water
    place 4000 121 -4002 minecraft:sugar_cane
    ctl wait 2 >/dev/null
    echo "  cane on $2 [$1]: $(ctl block 4000 121 -4002 2>/dev/null | jq -r '.block // empty')"
}
cane_leg vanilla minecraft:dirt
got=$(ctl block 4000 121 -4002 2>/dev/null | jq -r '.block // empty')
[ "$got" = minecraft:sugar_cane ] \
    || fail "the sugar cane did not survive on vanilla dirt: the probe itself is wrong ($got)"
cane_leg mod eternal_starlight:nightfall_grass_block
got=$(ctl block 4000 121 -4002 2>/dev/null | jq -r '.block // empty')
[ "$got" = minecraft:sugar_cane ] \
    || fail "the sugar cane did not survive the update on the #dirt tag: ${got:-none}"
console "gamerule random_tick_speed 1000" >/dev/null
ctl wait 120 >/dev/null
grown=$(ctl block 4000 122 -4002 2>/dev/null | jq -r '.block // empty')
console "gamerule random_tick_speed 3" >/dev/null
[ "$grown" = minecraft:sugar_cane ] \
    || fail "the sugar cane did not grow on the #dirt tag: 4000,122,-4002 is ${grown:-none}"
echo "  sugar cane: survived and grew (height 2) on nightfall_grass_block"
replace 4000 120 -4002 eternal_starlight:grimstone
ctl wait 3 >/dev/null
got=$(ctl block 4000 121 -4002 2>/dev/null | jq -r '.block // empty')
[ "$got" != minecraft:sugar_cane ] \
    || fail "the sugar cane survived on grimstone (in no tag): the #dirt assertion proves nothing"
echo "  sugar cane on grimstone: popped (${got:-air})"

place 4004 120 -4002 eternal_starlight:twilight_sand
place 4004 121 -4002 minecraft:cactus
ctl wait 3 >/dev/null
got=$(ctl block 4004 121 -4002 2>/dev/null | jq -r '.block // empty')
[ "$got" = minecraft:cactus ] \
    || fail "the cactus did not survive on twilight_sand (#sand): ${got:-none}"
echo "  cactus: survived on twilight_sand"
replace 4004 120 -4002 eternal_starlight:grimstone
ctl wait 3 >/dev/null
got=$(ctl block 4004 121 -4002 2>/dev/null | jq -r '.block // empty')
[ "$got" != minecraft:cactus ] \
    || fail "the cactus survived on grimstone (in no tag): the #sand assertion proves nothing"
echo "  cactus on grimstone: popped (${got:-air})"

# The huge mushroom: its can_place_on predicate is a worldgen predicate, bound
# to the generator's world-pack tags, so the dirt tag is carried in the
# registered pack too (the level's survival rules read the passive one).
# Bonemeal a mushroom on the tag's block and assert a stem appears; grimstone,
# in no tag, places nothing.
say "a bonemealed mushroom grows a huge mushroom on the #dirt tag, not on grimstone"
place 3999 120 -4000 eternal_starlight:nightfall_grass_block
place 3999 121 -4000 minecraft:brown_mushroom
place 4002 120 -3998 eternal_starlight:grimstone
place 4002 121 -3998 minecraft:brown_mushroom
console "item replace entity @s hotbar.8 with minecraft:bone_meal 64" >/dev/null
ctl wait 2 >/dev/null
echo "  select: $(ctl select 9 2>&1 || true)"
ctl look-at-block 3999 121 -4000 >/dev/null
# Vanilla's MushroomBlock.isBonemealSuccess is a 40 % roll
# (bonemeal.rs:538 `Kind::Mushroom => self.random().next_float() < 0.4`), so one
# click fails 60 % of the time by design. Retry until a stem appears; 12
# attempts leave a 0.6^12 ~ 0.2 % chance of a false red.
attempts=0
stem=
while [ "$attempts" -lt 12 ]; do
    attempts=$((attempts + 1))
    echo "  bonemeal over #dirt (attempt $attempts): $(ctl interact 3999 121 -4000 2>&1 || true)"
    ctl wait 5 >/dev/null
    stem=$(ctl block 3999 123 -4000 2>/dev/null | jq -r '.block // empty')
    [ "$stem" = minecraft:mushroom_stem ] && break
done
[ "$stem" = minecraft:mushroom_stem ] \
    || fail "the bonemealed mushroom over #dirt placed ${stem:-none} at 3999,123,-4000 after $attempts attempts, not a huge mushroom stem"
echo "  mushroom on nightfall_grass_block: huge mushroom stem at 3999,123,-4000 after $attempts attempt(s)"
ctl look-at-block 4002 121 -3998 >/dev/null
echo "  bonemeal over grimstone: $(ctl interact 4002 121 -3998 2>&1 || true)"
ctl wait 5 >/dev/null
stem=$(ctl block 4002 123 -3998 2>/dev/null | jq -r '.block // empty')
[ "$stem" != minecraft:mushroom_stem ] \
    || fail "the bonemealed mushroom over grimstone grew a stem: the #dirt assertion proves nothing"
echo "  mushroom on grimstone: no huge mushroom (${stem:-air})"

# The jar's cooking recipes the package carries: every ore block smelts in a
# furnace (and blasts in a blast furnace) into its resource item, the cobbled
# stones into their base stones. The recipes ride the registered pack, so this
# leg proves the recipe manager reads them. One tick from the finish is
# preloaded (26.3's block entity fields cooking_time_spent /
# cooking_total_time / lit_time_remaining, read from the pin's furnace.rs), so
# each recipe takes 3 ticks instead of 200: the furnace still matches the
# recipe and finishes it through its own tick, and the probe asserts both the
# output and that the input was consumed. A missing recipe leaves the input in
# slot 0 and no output (the red run's failure).
say "the carried cooking recipes smelt and blast their ores into the jar's items"
COOK_FAILURES=()
COOK_POS="4002 199 -4000"
cook_probe() { # recipe input output count block
    local recipe=$1 input=$2 output=$3 count=$4 block=$5
    local reply items put merge
    # Air first: a setblock of the same furnace state reports "Could not set the
    # block" and leaves the previous probe's block entity in place.
    console "execute in $DIM run setblock $COOK_POS minecraft:air" >/dev/null 2>&1 || true
    reply=$(console "execute in $DIM run setblock $COOK_POS $block" 2>&1) || true
    case "$reply" in
        *"Changed the block"*) ;;
        *) COOK_FAILURES+=("$recipe: could not place $block: $reply"); return ;;
    esac
    put=$(console "execute in $DIM run item replace block $COOK_POS container.0 with $input" 2>&1) || true
    merge=$(console "execute in $DIM run data merge block $COOK_POS {cooking_time_spent:199,cooking_total_time:200,lit_time_remaining:20}" 2>&1) || true
    ctl wait 3 >/dev/null
    items=$(console "execute in $DIM run data get block $COOK_POS Items" 2>&1) || true
    # The reply is JSON: the SNBT inside it quotes ids as \"…\", so the greps
    # read the backslashes stripped, or the positive check could never match.
    plain=${items//\\/}
    echo "  $recipe: $items (put: $put; merge: $merge)"
    if ! grep -q "id: \"$output\"" <<<"$plain"; then
        COOK_FAILURES+=("$recipe: no $output: $items")
    fi
    if grep -q "id: \"$input\"" <<<"$plain"; then
        COOK_FAILURES+=("$recipe: the input was not consumed: $items")
    fi
    # SNBT may omit `count` when it is 1; a wrong count is still caught.
    if ! grep -q "count: $count" <<<"$plain"; then
        if [ "$count" -ne 1 ] || grep -q "count:" <<<"$plain"; then
            COOK_FAILURES+=("$recipe: not a count of $count: $items")
        fi
    fi
}
cook_probe deepsilver_ingot_blasting_from_eternal_ice_deepsilver_ore eternal_starlight:eternal_ice_deepsilver_ore eternal_starlight:deepsilver_ingot 1 minecraft:blast_furnace
cook_probe deepsilver_ingot_blasting_from_grimstone_deepsilver_ore eternal_starlight:grimstone_deepsilver_ore eternal_starlight:deepsilver_ingot 1 minecraft:blast_furnace
cook_probe deepsilver_ingot_blasting_from_haze_ice_deepsilver_ore eternal_starlight:haze_ice_deepsilver_ore eternal_starlight:deepsilver_ingot 1 minecraft:blast_furnace
cook_probe deepsilver_ingot_blasting_from_nightfall_mud_deepsilver_ore eternal_starlight:nightfall_mud_deepsilver_ore eternal_starlight:deepsilver_ingot 1 minecraft:blast_furnace
cook_probe deepsilver_ingot_blasting_from_packed_nightfall_mud_deepsilver_ore eternal_starlight:packed_nightfall_mud_deepsilver_ore eternal_starlight:deepsilver_ingot 1 minecraft:blast_furnace
cook_probe deepsilver_ingot_blasting_from_raw_deepsilver eternal_starlight:raw_deepsilver eternal_starlight:deepsilver_ingot 1 minecraft:blast_furnace
cook_probe deepsilver_ingot_blasting_from_voidstone_deepsilver_ore eternal_starlight:voidstone_deepsilver_ore eternal_starlight:deepsilver_ingot 1 minecraft:blast_furnace
cook_probe deepsilver_ingot_smelting_from_eternal_ice_deepsilver_ore eternal_starlight:eternal_ice_deepsilver_ore eternal_starlight:deepsilver_ingot 1 minecraft:furnace
cook_probe deepsilver_ingot_smelting_from_grimstone_deepsilver_ore eternal_starlight:grimstone_deepsilver_ore eternal_starlight:deepsilver_ingot 1 minecraft:furnace
cook_probe deepsilver_ingot_smelting_from_haze_ice_deepsilver_ore eternal_starlight:haze_ice_deepsilver_ore eternal_starlight:deepsilver_ingot 1 minecraft:furnace
cook_probe deepsilver_ingot_smelting_from_nightfall_mud_deepsilver_ore eternal_starlight:nightfall_mud_deepsilver_ore eternal_starlight:deepsilver_ingot 1 minecraft:furnace
cook_probe deepsilver_ingot_smelting_from_packed_nightfall_mud_deepsilver_ore eternal_starlight:packed_nightfall_mud_deepsilver_ore eternal_starlight:deepsilver_ingot 1 minecraft:furnace
cook_probe deepsilver_ingot_smelting_from_raw_deepsilver eternal_starlight:raw_deepsilver eternal_starlight:deepsilver_ingot 1 minecraft:furnace
cook_probe deepsilver_ingot_smelting_from_voidstone_deepsilver_ore eternal_starlight:voidstone_deepsilver_ore eternal_starlight:deepsilver_ingot 1 minecraft:furnace
cook_probe grimstone_smelting_from_cobbled_grimstone eternal_starlight:cobbled_grimstone eternal_starlight:grimstone 1 minecraft:furnace
cook_probe malarite_blasting_from_grimstone_malarite_ore eternal_starlight:grimstone_malarite_ore eternal_starlight:malarite 1 minecraft:blast_furnace
cook_probe malarite_blasting_from_nightfall_mud_malarite_ore eternal_starlight:nightfall_mud_malarite_ore eternal_starlight:malarite 1 minecraft:blast_furnace
cook_probe malarite_blasting_from_packed_nightfall_mud_malarite_ore eternal_starlight:packed_nightfall_mud_malarite_ore eternal_starlight:malarite 1 minecraft:blast_furnace
cook_probe malarite_blasting_from_voidstone_malarite_ore eternal_starlight:voidstone_malarite_ore eternal_starlight:malarite 1 minecraft:blast_furnace
cook_probe malarite_smelting_from_grimstone_malarite_ore eternal_starlight:grimstone_malarite_ore eternal_starlight:malarite 1 minecraft:furnace
cook_probe malarite_smelting_from_nightfall_mud_malarite_ore eternal_starlight:nightfall_mud_malarite_ore eternal_starlight:malarite 1 minecraft:furnace
cook_probe malarite_smelting_from_packed_nightfall_mud_malarite_ore eternal_starlight:packed_nightfall_mud_malarite_ore eternal_starlight:malarite 1 minecraft:furnace
cook_probe malarite_smelting_from_voidstone_malarite_ore eternal_starlight:voidstone_malarite_ore eternal_starlight:malarite 1 minecraft:furnace
cook_probe redstone_blasting_from_eternal_ice_redstone_ore eternal_starlight:eternal_ice_redstone_ore minecraft:redstone 1 minecraft:blast_furnace
cook_probe redstone_blasting_from_grimstone_redstone_ore eternal_starlight:grimstone_redstone_ore minecraft:redstone 1 minecraft:blast_furnace
cook_probe redstone_blasting_from_haze_ice_redstone_ore eternal_starlight:haze_ice_redstone_ore minecraft:redstone 1 minecraft:blast_furnace
cook_probe redstone_blasting_from_voidstone_redstone_ore eternal_starlight:voidstone_redstone_ore minecraft:redstone 1 minecraft:blast_furnace
cook_probe redstone_smelting_from_eternal_ice_redstone_ore eternal_starlight:eternal_ice_redstone_ore minecraft:redstone 1 minecraft:furnace
cook_probe redstone_smelting_from_grimstone_redstone_ore eternal_starlight:grimstone_redstone_ore minecraft:redstone 1 minecraft:furnace
cook_probe redstone_smelting_from_haze_ice_redstone_ore eternal_starlight:haze_ice_redstone_ore minecraft:redstone 1 minecraft:furnace
cook_probe redstone_smelting_from_voidstone_redstone_ore eternal_starlight:voidstone_redstone_ore minecraft:redstone 1 minecraft:furnace
cook_probe saltpeter_powder_blasting_from_eternal_ice_saltpeter_ore eternal_starlight:eternal_ice_saltpeter_ore eternal_starlight:saltpeter_powder 1 minecraft:blast_furnace
cook_probe saltpeter_powder_blasting_from_grimstone_saltpeter_ore eternal_starlight:grimstone_saltpeter_ore eternal_starlight:saltpeter_powder 1 minecraft:blast_furnace
cook_probe saltpeter_powder_blasting_from_haze_ice_saltpeter_ore eternal_starlight:haze_ice_saltpeter_ore eternal_starlight:saltpeter_powder 1 minecraft:blast_furnace
cook_probe saltpeter_powder_blasting_from_voidstone_saltpeter_ore eternal_starlight:voidstone_saltpeter_ore eternal_starlight:saltpeter_powder 1 minecraft:blast_furnace
cook_probe saltpeter_powder_smelting_from_eternal_ice_saltpeter_ore eternal_starlight:eternal_ice_saltpeter_ore eternal_starlight:saltpeter_powder 1 minecraft:furnace
cook_probe saltpeter_powder_smelting_from_grimstone_saltpeter_ore eternal_starlight:grimstone_saltpeter_ore eternal_starlight:saltpeter_powder 1 minecraft:furnace
cook_probe saltpeter_powder_smelting_from_haze_ice_saltpeter_ore eternal_starlight:haze_ice_saltpeter_ore eternal_starlight:saltpeter_powder 1 minecraft:furnace
cook_probe saltpeter_powder_smelting_from_voidstone_saltpeter_ore eternal_starlight:voidstone_saltpeter_ore eternal_starlight:saltpeter_powder 1 minecraft:furnace
cook_probe starcore_blasting_from_eternal_ice_starcore_ore eternal_starlight:eternal_ice_starcore_ore eternal_starlight:starcore 1 minecraft:blast_furnace
cook_probe starcore_blasting_from_grimstone_starcore_ore eternal_starlight:grimstone_starcore_ore eternal_starlight:starcore 1 minecraft:blast_furnace
cook_probe starcore_blasting_from_haze_ice_starcore_ore eternal_starlight:haze_ice_starcore_ore eternal_starlight:starcore 1 minecraft:blast_furnace
cook_probe starcore_blasting_from_voidstone_starcore_ore eternal_starlight:voidstone_starcore_ore eternal_starlight:starcore 1 minecraft:blast_furnace
cook_probe starcore_smelting_from_eternal_ice_starcore_ore eternal_starlight:eternal_ice_starcore_ore eternal_starlight:starcore 1 minecraft:furnace
cook_probe starcore_smelting_from_grimstone_starcore_ore eternal_starlight:grimstone_starcore_ore eternal_starlight:starcore 1 minecraft:furnace
cook_probe starcore_smelting_from_haze_ice_starcore_ore eternal_starlight:haze_ice_starcore_ore eternal_starlight:starcore 1 minecraft:furnace
cook_probe starcore_smelting_from_voidstone_starcore_ore eternal_starlight:voidstone_starcore_ore eternal_starlight:starcore 1 minecraft:furnace
cook_probe starlit_diamond_blasting_from_eternal_ice_starlit_diamond_ore eternal_starlight:eternal_ice_starlit_diamond_ore eternal_starlight:starlit_diamond 1 minecraft:blast_furnace
cook_probe starlit_diamond_blasting_from_grimstone_starlit_diamond_ore eternal_starlight:grimstone_starlit_diamond_ore eternal_starlight:starlit_diamond 1 minecraft:blast_furnace
cook_probe starlit_diamond_blasting_from_haze_ice_starlit_diamond_ore eternal_starlight:haze_ice_starlit_diamond_ore eternal_starlight:starlit_diamond 1 minecraft:blast_furnace
cook_probe starlit_diamond_blasting_from_voidstone_starlit_diamond_ore eternal_starlight:voidstone_starlit_diamond_ore eternal_starlight:starlit_diamond 1 minecraft:blast_furnace
cook_probe starlit_diamond_smelting_from_eternal_ice_starlit_diamond_ore eternal_starlight:eternal_ice_starlit_diamond_ore eternal_starlight:starlit_diamond 1 minecraft:furnace
cook_probe starlit_diamond_smelting_from_grimstone_starlit_diamond_ore eternal_starlight:grimstone_starlit_diamond_ore eternal_starlight:starlit_diamond 1 minecraft:furnace
cook_probe starlit_diamond_smelting_from_haze_ice_starlit_diamond_ore eternal_starlight:haze_ice_starlit_diamond_ore eternal_starlight:starlit_diamond 1 minecraft:furnace
cook_probe starlit_diamond_smelting_from_voidstone_starlit_diamond_ore eternal_starlight:voidstone_starlit_diamond_ore eternal_starlight:starlit_diamond 1 minecraft:furnace
cook_probe voidstone_smelting_from_cobbled_voidstone eternal_starlight:cobbled_voidstone eternal_starlight:voidstone 1 minecraft:furnace

# The jar's crafting-table recipes the package carries: the deepsilver
# compacting recipes (ingot <-> nuggets, ingot <-> block, raw <-> raw block) and
# the vanilla-output shaped recipes keyed on c:ingots/deepsilver (bucket,
# cauldron, shears, shield). A crafting table has no block entity, so the menu
# is the only path: fill the 3x3 grid (slots 100..108, row-major) with clicks and
# shift-click the result (200). Each spec is the recipe's own pattern cell.
say "the carried crafting recipes craft in a crafting table"
CRAFT_X=4008
CRAFT_Y=199
CRAFT_Z=-4000
CRAFT_FAILURES=()
craft_slots() { ctl screen | jq -c '[.slots[] | {slot: .slot, item: (.item // "none"), count: (.count // 1)}]'; }
menu_slot_of() { # item -> the first player-inventory slot holding it, or -1
    craft_slots | jq -r --arg i "$1" '[.[] | select(.slot < 100) | select(.item == $i)] | first | .slot // -1'
}
menu_count() { # item -> total in the player slots
    craft_slots | jq -r --arg i "$1" '[.[] | select(.slot < 100) | select(.item == $i) | .count] | add // 0'
}
grid_left() {
    craft_slots | jq -r '[.[] | select(.slot >= 100 and .slot < 200) | select(.item != "none")] | length'
}
craft_probe() { # label output count slot=item ...
    local label=$1 output=$2 count=$3
    shift 3
    local spec item src total reply empty
    ctl close >/dev/null 2>&1 || true
    console "clear @s" >/dev/null 2>&1 || true
    console "execute in $DIM run fill $((CRAFT_X - 1)) 198 $((CRAFT_Z - 1)) $((CRAFT_X + 1)) 198 $((CRAFT_Z + 1)) minecraft:stone" >/dev/null 2>&1 || true
    console "execute in $DIM run setblock $CRAFT_X $CRAFT_Y $CRAFT_Z minecraft:crafting_table" >/dev/null 2>&1 || true
    console "execute in $DIM run tp @s $CRAFT_X.5 $CRAFT_Y $((CRAFT_Z + 2)).5" >/dev/null 2>&1 || true
    for spec in "$@"; do
        console "give @s ${spec#*=} 1" >/dev/null 2>&1 || true
    done
    ctl wait 3 >/dev/null
    # An empty hand opens the table; a held block would be placed against it.
    empty=$(ctl inventory | jq -r '[.hotbar[] | select(.item == null) | .slot] | first // -1')
    if [ "$empty" != -1 ]; then ctl select "$((empty + 1))" >/dev/null; fi
    ctl look-at-block $CRAFT_X $CRAFT_Y $CRAFT_Z >/dev/null 2>&1 || true
    reply=$(ctl interact $CRAFT_X $CRAFT_Y $CRAFT_Z 2>&1) || true
    echo "  $label: interact $reply"
    if [ "$(craft_slots | jq '[.[] | select(.slot == 100)] | length')" != 1 ]; then
        CRAFT_FAILURES+=("$label: the crafting menu did not open: $reply")
        return
    fi
    # One pickup per distinct item, one right-click per cell, then the rest back.
    for item in $(for spec in "$@"; do echo "${spec#*=}"; done | sort -u); do
        src=$(menu_slot_of "$item")
        if [ "$src" = -1 ]; then
            CRAFT_FAILURES+=("$label: $item is in no inventory slot")
            continue
        fi
        ctl click-slot "$src" >/dev/null || { CRAFT_FAILURES+=("$label: the pickup click on $src failed"); return; }
        for spec in "$@"; do
            [ "${spec#*=}" = "$item" ] || continue
            ctl click-slot "${spec%%=*}" right >/dev/null || { CRAFT_FAILURES+=("$label: the click on ${spec%%=*} failed"); return; }
        done
        ctl click-slot "$src" >/dev/null || { CRAFT_FAILURES+=("$label: the return click on $src failed"); return; }
    done
    ctl wait 2 >/dev/null
    ctl click-slot 200 shift >/dev/null || { CRAFT_FAILURES+=("$label: the result click failed"); return; }
    ctl wait 2 >/dev/null
    total=$(menu_count "$output")
    echo "  $label: $output x$total (want $count), grid left $(grid_left)"
    [ "$total" = "$count" ] || CRAFT_FAILURES+=("$label: $output x$total, not $count")
    [ "$(grid_left)" = 0 ] || CRAFT_FAILURES+=("$label: the grid is not empty after the craft")
    ctl close >/dev/null 2>&1 || true
}
craft_probe deepsilver_ingot_from_nuggets eternal_starlight:deepsilver_ingot 1 100=eternal_starlight:deepsilver_nugget 101=eternal_starlight:deepsilver_nugget 102=eternal_starlight:deepsilver_nugget 103=eternal_starlight:deepsilver_nugget 104=eternal_starlight:deepsilver_nugget 105=eternal_starlight:deepsilver_nugget 106=eternal_starlight:deepsilver_nugget 107=eternal_starlight:deepsilver_nugget 108=eternal_starlight:deepsilver_nugget
craft_probe deepsilver_nugget eternal_starlight:deepsilver_nugget 9 100=eternal_starlight:deepsilver_ingot
craft_probe deepsilver_block eternal_starlight:deepsilver_block 1 100=eternal_starlight:deepsilver_ingot 101=eternal_starlight:deepsilver_ingot 102=eternal_starlight:deepsilver_ingot 103=eternal_starlight:deepsilver_ingot 104=eternal_starlight:deepsilver_ingot 105=eternal_starlight:deepsilver_ingot 106=eternal_starlight:deepsilver_ingot 107=eternal_starlight:deepsilver_ingot 108=eternal_starlight:deepsilver_ingot
craft_probe deepsilver_ingot_from_deepsilver_block eternal_starlight:deepsilver_ingot 9 100=eternal_starlight:deepsilver_block
craft_probe raw_deepsilver_block eternal_starlight:raw_deepsilver_block 1 100=eternal_starlight:raw_deepsilver 101=eternal_starlight:raw_deepsilver 102=eternal_starlight:raw_deepsilver 103=eternal_starlight:raw_deepsilver 104=eternal_starlight:raw_deepsilver 105=eternal_starlight:raw_deepsilver 106=eternal_starlight:raw_deepsilver 107=eternal_starlight:raw_deepsilver 108=eternal_starlight:raw_deepsilver
craft_probe raw_deepsilver_from_raw_deepsilver_block eternal_starlight:raw_deepsilver 9 100=eternal_starlight:raw_deepsilver_block
craft_probe bucket_from_deepsilver_ingot minecraft:bucket 1 100=eternal_starlight:deepsilver_ingot 102=eternal_starlight:deepsilver_ingot 104=eternal_starlight:deepsilver_ingot
craft_probe cauldron_from_deepsilver_ingot minecraft:cauldron 1 100=eternal_starlight:deepsilver_ingot 102=eternal_starlight:deepsilver_ingot 103=eternal_starlight:deepsilver_ingot 105=eternal_starlight:deepsilver_ingot 106=eternal_starlight:deepsilver_ingot 107=eternal_starlight:deepsilver_ingot 108=eternal_starlight:deepsilver_ingot
craft_probe shears_from_deepsilver_ingot minecraft:shears 1 100=eternal_starlight:deepsilver_ingot 104=eternal_starlight:deepsilver_ingot
craft_probe shield_from_deepsilver_ingot minecraft:shield 1 100=minecraft:oak_planks 101=eternal_starlight:deepsilver_ingot 102=minecraft:oak_planks 103=minecraft:oak_planks 104=minecraft:oak_planks 105=minecraft:oak_planks 107=minecraft:oak_planks
craft_probe deepsilver_bars eternal_starlight:deepsilver_bars 16 100=eternal_starlight:deepsilver_ingot 101=eternal_starlight:deepsilver_ingot 102=eternal_starlight:deepsilver_ingot 103=eternal_starlight:deepsilver_ingot 104=eternal_starlight:deepsilver_ingot 105=eternal_starlight:deepsilver_ingot
craft_probe deepsilver_grate eternal_starlight:deepsilver_grate 4 101=eternal_starlight:deepsilver_block 103=eternal_starlight:deepsilver_block 105=eternal_starlight:deepsilver_block 107=eternal_starlight:deepsilver_block
craft_probe starcore_block eternal_starlight:starcore_block 1 100=eternal_starlight:starcore 101=eternal_starlight:starcore 102=eternal_starlight:starcore 103=eternal_starlight:starcore 104=eternal_starlight:starcore 105=eternal_starlight:starcore 106=eternal_starlight:starcore 107=eternal_starlight:starcore 108=eternal_starlight:starcore
craft_probe starcore_from_starcore_block eternal_starlight:starcore 9 100=eternal_starlight:starcore_block

# The stonecutting recipe: the stonecutter menu is the only path. deepsilver_block
# has exactly one stonecutting recipe (the grate), so the recipe list's first
# cell is it. The cell is a drawn target, not a menu slot, so the click goes to
# its GUI position (52..68 x 14..32 -> centre 60,23) through the station's own
# click-gui command, which is relative to the menu's top-left corner.
# The recipe manager's own view (a pin command, server side): an id it does
# not know is refused, so this tells a listing failure from a loading failure.
say "the stonecutting recipes are known to the server"
for r in minecraft:andesite_slab_from_andesite_stonecutting eternal_starlight:deepsilver_grate_from_deepsilver_block_stonecutting; do
    echo "  recipe give $r: $(console "recipe give @s $r")"
done
console "clear @s" >/dev/null 2>&1 || true
say "the carried stonecutting recipe crafts in a stonecutter"
SC_FAILURES=()
stonecut_probe() { # label output count input; output=any accepts whatever is listed
    local label=$1 output=$2 count=$3 input=$4
    local reply src empty total left
    ctl close >/dev/null 2>&1 || true
    console "clear @s" >/dev/null 2>&1 || true
    console "execute in $DIM run fill $((CRAFT_X - 1)) 198 $((CRAFT_Z - 1)) $((CRAFT_X + 1)) 198 $((CRAFT_Z + 1)) minecraft:stone" >/dev/null 2>&1 || true
    console "execute in $DIM run setblock $CRAFT_X $CRAFT_Y $CRAFT_Z minecraft:stonecutter" >/dev/null 2>&1 || true
    console "execute in $DIM run tp @s $CRAFT_X.5 $CRAFT_Y $((CRAFT_Z + 2)).5" >/dev/null 2>&1 || true
    console "give @s $input 1" >/dev/null 2>&1 || true
    ctl wait 3 >/dev/null
    empty=$(ctl inventory | jq -r '[.hotbar[] | select(.item == null) | .slot] | first // -1')
    if [ "$empty" != -1 ]; then ctl select "$((empty + 1))" >/dev/null; fi
    ctl look-at-block $CRAFT_X $CRAFT_Y $CRAFT_Z >/dev/null 2>&1 || true
    reply=$(ctl interact $CRAFT_X $CRAFT_Y $CRAFT_Z 2>&1) || true
    echo "  $label: interact $reply"
    src=$(menu_slot_of "$input")
    if [ "$src" = -1 ]; then
        SC_FAILURES+=("$label: $input is in no inventory slot")
        return
    fi
    ctl click-slot "$src" >/dev/null || { SC_FAILURES+=("$label: the pickup click failed"); return; }
    ctl click-slot 600 >/dev/null || { SC_FAILURES+=("$label: the input click failed"); return; }
    ctl wait 5 >/dev/null
    # click-gui is a control-socket command (station_control.rs), not a game
    # console command: through `console` it answered "Unknown command".
    # The click selects a recipe only when the station already sees the input,
    # so retry until the result slot holds something, and print the state.
    local attempt result
    for attempt in 1 2 3 4 5; do
        reply=$(ctl click-gui 60 23 2>&1) || true
        ctl wait 5 >/dev/null
        result=$(craft_slots | jq -r '.[] | select(.slot == 650) | select(.item != "none") | "\(.item) x\(.count)"' 2>/dev/null)
        echo "  $label: recipe click $attempt $reply -> result slot ${result:-none}"
        [ -n "$result" ] && break
    done
    echo "  $label: menu $(ctl menu 2>/dev/null | jq -c '{recipes: .info.recipes, selected: .info.selected, result: .info.result}' 2>/dev/null)"
    [ -n "$result" ] || SC_FAILURES+=("$label: the recipe was never selected (result slot empty)")
    ctl click-slot 650 shift >/dev/null || { SC_FAILURES+=("$label: the result click failed"); return; }
    ctl wait 5 >/dev/null
    left=$(craft_slots | jq -r '[.[] | select(.slot == 600) | select(.item != "none")] | length')
    if [ "$output" = any ]; then
        # The differential: a vanilla recipe must list and craft, or the
        # stonecutter path itself - not the mod's recipe - is what failed.
        echo "  $label: any recipe crafted, input left $left"
        [ "$left" = 0 ] || SC_FAILURES+=("$label: no recipe listed or crafted for $input (input left $left)")
        ctl close >/dev/null 2>&1 || true
        return
    fi
    total=$(menu_count "$output")
    echo "  $label: $output x$total (want $count), input left $left"
    [ "$total" = "$count" ] || SC_FAILURES+=("$label: $output x$total, not $count")
    [ "$left" = 0 ] || SC_FAILURES+=("$label: the input was not consumed")
    ctl close >/dev/null 2>&1 || true
}
stonecut_probe vanilla_andesite_control any 0 minecraft:andesite
[ "${#SC_FAILURES[@]}" -eq 0 ] || fail "the stonecutter path itself failed on a vanilla recipe: ${SC_FAILURES[*]}"
stonecut_probe deepsilver_grate_from_deepsilver_block eternal_starlight:deepsilver_grate 4 eternal_starlight:deepsilver_block

# The differential: a vanilla input must list vanilla recipes in the same
# menu, so an empty list for the mod's recipe is the recipe's fault, not the
# stonecutter machinery's.
say "the stonecutter control: a vanilla input lists vanilla recipes"
ctl close >/dev/null 2>&1 || true
console "clear @s" >/dev/null 2>&1 || true
console "execute in $DIM run setblock $CRAFT_X $CRAFT_Y $CRAFT_Z minecraft:stonecutter" >/dev/null 2>&1 || true
console "execute in $DIM run tp @s $CRAFT_X.5 $CRAFT_Y $((CRAFT_Z + 2)).5" >/dev/null 2>&1 || true
console "give @s minecraft:stone 1" >/dev/null 2>&1 || true
ctl wait 3 >/dev/null
empty=$(ctl inventory | jq -r '[.hotbar[] | select(.item == null) | .slot] | first // -1')
if [ "$empty" != -1 ]; then ctl select "$((empty + 1))" >/dev/null; fi
ctl look-at-block $CRAFT_X $CRAFT_Y $CRAFT_Z >/dev/null 2>&1 || true
ctl interact $CRAFT_X $CRAFT_Y $CRAFT_Z >/dev/null 2>&1 || true
src=$(menu_slot_of minecraft:stone)
if [ "$src" = -1 ]; then
    fail "the vanilla control could not get minecraft:stone into the stonecutter"
fi
ctl click-slot "$src" >/dev/null || fail "the vanilla control pickup click failed"
ctl click-slot 600 >/dev/null || fail "the vanilla control input click failed"
ctl wait 5 >/dev/null
vanilla_list=$(ctl menu 2>/dev/null | jq -r '.info.recipes | length' 2>/dev/null)
echo "  vanilla stone in the stonecutter: ${vanilla_list:-unreadable} recipes listed"
[ "${vanilla_list:-0}" -gt 0 ] || fail "the stonecutter lists no vanilla recipes for minecraft:stone either: the station machinery, not the carried recipe, is the failure"
ctl close >/dev/null 2>&1 || true

# The two deepsilver blocks: placed, read back and mined in survival (a
# creative break drops nothing) with an iron pickaxe, asserting the drop.
# raw_deepsilver_block is the upstream defect this slice fixed: the jar tags it
# nowhere, so without the campaign fix it breaks by hand and drops nothing.
say "the deepsilver blocks are placed, read back and mined"
console "execute in $DIM run tp @s 4000 120 -4000" >/dev/null || true
console "gamemode survival @a" >/dev/null 2>&1 || true
console "item replace entity @s hotbar.0 with minecraft:iron_pickaxe" >/dev/null 2>&1 || true
ctl wait 3 >/dev/null
ctl select 1 >/dev/null
# Clear the line of sight first: an earlier probe's block stops the break ray
# ("no face ... is visible from here", run 50791137336) and the block is never hit.
console "execute in $DIM run fill 4001 120 -4001 4004 122 -3999 minecraft:air" >/dev/null 2>&1 || true
for block in deepsilver_block raw_deepsilver_block deepsilver_bars deepsilver_grate starcore_block blazing_starcore_block starcore_light; do
    place 4002 120 -4000 eternal_starlight:$block
    # The pickup teleport below moves the player; come back to the probe's own
    # viewpoint each time or a thin block's face is occluded by the ground
    # (run 50952456495: the bars' break ray hit minecraft:stone at 4004,119,-4001).
    console "execute in $DIM run tp @s 4000 120 -4000" >/dev/null 2>&1 || true
    ctl look-at-block 4002 120 -4000 >/dev/null 2>&1 || true
    ctl wait 3 >/dev/null
    # The client copy can lag a console write by a tick; the server-side
    # predicate is the authoritative read-back (the tag phase reads the same way).
    got=$(ctl block 4002 120 -4000 2>/dev/null | jq -r '.block // empty')
    readback=$(console "execute in $DIM if block 4002 120 -4000 eternal_starlight:$block" 2>&1) || true
    echo "  placed $block: client ${got:-none}, server $readback"
    grep -q 'Test passed' <<<"$readback" || fail "the placed $block is not read back by the server: $readback"
    before=$(ctl inventory | jq -r --arg i "eternal_starlight:$block" '.counts[$i] // 0')
    reply=$(ctl break 4002 120 -4000 2>&1) || true
    echo "  break $block: $reply"
    case "$reply" in
        # A stateful block's id carries its state: deepsilver_bars[east=false,…].
        *"\"block_before\":\"eternal_starlight:$block"*) ;;
        *) fail "the break did not hit $block: $reply" ;;
    esac
    # The break reply is the server's own loot readout: it must carry the block.
    dropped=$(jq -r --arg b "eternal_starlight:$block" '.drops[$b] // 0' <<<"$reply" 2>/dev/null)
    [ "$dropped" = 1 ] || fail "the $block break dropped $dropped in its own reply, not 1"
    # The drop lands a couple of blocks away (random spawn offset) and the
    # `collect` walk can time out before reaching it (runs 50854388460 and
    # 50946604375: the reply carried the drop but the inventory stayed 0).
    # Teleport onto the dropped item's own position (jq joins the array to
    # "x y z"), then collect as the sweep.
    itempos=$(jq -r '.on_ground[0].pos | if . then join(" ") else empty end' <<<"$reply" 2>/dev/null)
    if [ -n "$itempos" ]; then
        console "execute in $DIM run tp @s $itempos" >/dev/null 2>&1 || true
        ctl wait 2 >/dev/null
    fi
    ctl collect 6 >/dev/null 2>&1 || true
    ctl wait 3 >/dev/null
    after=$(ctl inventory | jq -r --arg i "eternal_starlight:$block" '.counts[$i] // 0')
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        [ $((after - before)) = 1 ] && break
        ctl collect 6 >/dev/null 2>&1 || true
        ctl wait 3 >/dev/null
        after=$(ctl inventory | jq -r --arg i "eternal_starlight:$block" '.counts[$i] // 0')
    done
    echo "  $block drop: $before -> $after"
    [ $((after - before)) = 1 ] || fail "mining $block dropped $((after - before)), not 1: a block in no mineable tag breaks by hand and drops nothing"
done
console "gamemode creative @a" >/dev/null 2>&1 || true
ctl wait 2 >/dev/null

# starcore_block's lava absorb (StarcoreBlock): the block runs a breadth-first
# search from itself (6 deep, 65 accepted, vanilla's traversal) that drains every
# connected lava cell, and becomes blazing_starcore_block when it found one.
# The lava is written AFTER the block: at this pin a part hears its neighbours
# changing, not its own placement, so the lava's write is the neighbour update
# the class's neighborChanged expresses (notes.md records the placement gap).
say "starcore_block absorbs connected lava and becomes blazing_starcore_block"
console "execute in $DIM run tp @s 4000 120 -4000" >/dev/null
ctl wait 3 >/dev/null
place 4012 120 -4000 eternal_starlight:starcore_block
place 4012 121 -4000 minecraft:lava
ctl wait 5 >/dev/null
reply=$(console "execute in $DIM if block 4012 120 -4000 eternal_starlight:blazing_starcore_block" 2>&1) || true
echo "  starcore beside lava: $reply"
grep -q 'Test passed' <<<"$reply" \
    || fail "the starcore block beside lava did not become blazing_starcore_block: $reply"
reply=$(console "execute in $DIM if block 4012 121 -4000 minecraft:air" 2>&1) || true
echo "  the lava it absorbed: $reply"
grep -q 'Test passed' <<<"$reply" \
    || fail "the absorbed lava cell is not air: $reply"
# The differential: the same block with no lava near it stays starcore_block, so
# a part that converted unconditionally would fail here.
place 4014 120 -4000 eternal_starlight:starcore_block
ctl wait 5 >/dev/null
reply=$(console "execute in $DIM if block 4014 120 -4000 eternal_starlight:starcore_block" 2>&1) || true
echo "  starcore with no lava: $reply"
grep -q 'Test passed' <<<"$reply" \
    || fail "the starcore block with no lava did not stay starcore_block: $reply"

# BlazingStarcoreBlock's water revert (BlazingStarcoreBlock.java:38-51):
# isAffectedByFluid checks the six face-adjacent fluid states plus the block's
# own state's fluid; getStateForPlacement and updateShape then answer
# starcore_block's default state instead of the blazing block.
# A clear probe strip keeps generated terrain out of the assertions.
console "execute in $DIM run fill 4015 119 -4002 4030 123 -3998 minecraft:air" >/dev/null 2>&1 || true
say "blazing_starcore_block reverts to starcore_block when water touches it"
console "execute in $DIM run tp @s 4000 120 -4000" >/dev/null
ctl wait 3 >/dev/null
place 4016 120 -4000 eternal_starlight:blazing_starcore_block
ctl wait 3 >/dev/null
reply=$(console "execute in $DIM if block 4016 120 -4000 eternal_starlight:blazing_starcore_block" 2>&1) || true
echo "  blazing before water: $reply"
grep -q 'Test passed' <<<"$reply" \
    || fail "the dry blazing block did not start as blazing_starcore_block: $reply"
# No air pre-step: the water's setblock is itself the neighbour update that
# asks updateShape on the blazing block.
replace 4017 120 -4000 minecraft:water
ctl wait 5 >/dev/null
reply=$(console "execute in $DIM if block 4016 120 -4000 eternal_starlight:starcore_block" 2>&1) || true
echo "  blazing beside water: $reply"
grep -q 'Test passed' <<<"$reply" \
    || fail "the blazing block beside water did not revert to starcore_block: $reply"
# Clear the water (and every water that flowed from it) before the
# differential: the same block with dry neighbours stays blazing. Water flows
# seven blocks, so the control must be a separate dry cell, not a neighbour
# (run 51706740802 measured a control beside the source reverting).
console "execute in $DIM run fill 4015 119 -4002 4030 123 -3998 minecraft:air" >/dev/null 2>&1 || true
ctl wait 3 >/dev/null
place 4016 120 -4000 eternal_starlight:blazing_starcore_block
ctl wait 5 >/dev/null
reply=$(console "execute in $DIM if block 4016 120 -4000 eternal_starlight:blazing_starcore_block" 2>&1) || true
echo "  blazing with no water: $reply"
grep -q 'Test passed' <<<"$reply" \
    || fail "the blazing block with no water did not stay blazing_starcore_block: $reply"
# The placement path (getStateForPlacement): place the item on a stone floor
# beside a water source; the state that lands must already be starcore_block.
# The water is written immediately before ctl place: a water source's first
# flow tick is five ticks away, and the placement needs it still at 4020.
place 4021 119 -4000 minecraft:stone
console "execute in $DIM run tp @s 4021.5 120 -3998.5" >/dev/null
# ctl place uses the held hotbar item; ctl give alone lands in the main
# inventory (measured, run 51708953696).
console "execute in $DIM run item replace entity @s hotbar.0 with eternal_starlight:blazing_starcore_block" >/dev/null 2>&1 || true
ctl wait 2 >/dev/null
ctl select 1 >/dev/null
console "execute in $DIM run setblock 4020 120 -4000 minecraft:water" >/dev/null 2>&1 || true
reply=$(ctl place 4021 120 -4000 2>&1) || true
echo "  place blazing beside water: $reply"
ctl wait 3 >/dev/null
reply=$(console "execute in $DIM if block 4021 120 -4000 eternal_starlight:starcore_block" 2>&1) || true
echo "  state for placement beside water: $reply"
grep -q 'Test passed' <<<"$reply" \
    || fail "placing blazing_starcore_block beside water did not yield starcore_block: $reply"
console "execute in $DIM run fill 4015 119 -4002 4030 123 -3998 minecraft:air" >/dev/null 2>&1 || true
ctl wait 3 >/dev/null

# BlazingStarcoreBlock.useItemOn (line 54-62): a pickaxe destroys the blazing
# block without drops and puts starcore_light in its place, damaging the tool by
# one. The starcore_block control proves the hook belongs to the blazing block.
say "a pickaxe on blazing_starcore_block makes starcore_light"
place 4024 120 -4000 eternal_starlight:blazing_starcore_block
console "execute in $DIM run item replace entity @s hotbar.0 with minecraft:iron_pickaxe" >/dev/null 2>&1 || true
console "execute in $DIM run tp @s 4022 120 -4000" >/dev/null
ctl wait 2 >/dev/null
ctl select 1 >/dev/null
ctl look-at-block 4024 120 -4000 >/dev/null 2>&1 || true
reply=$(ctl interact 4024 120 -4000 --sneak 2>&1) || true
echo "  pickaxe use on blazing: $reply"
ctl wait 3 >/dev/null
reply=$(console "execute in $DIM if block 4024 120 -4000 eternal_starlight:starcore_light" 2>&1) || true
echo "  pickaxe -> starcore_light: $reply"
grep -q 'Test passed' <<<"$reply" \
    || fail "a pickaxe on blazing_starcore_block did not make starcore_light: $reply"
place 4026 120 -4000 eternal_starlight:starcore_block
console "execute in $DIM run tp @s 4022 120 -4000" >/dev/null
ctl wait 2 >/dev/null
ctl look-at-block 4026 120 -4000 >/dev/null 2>&1 || true
reply=$(ctl interact 4026 120 -4000 --sneak 2>&1) || true
echo "  pickaxe use on starcore control: $reply"
ctl wait 3 >/dev/null
reply=$(console "execute in $DIM if block 4026 120 -4000 eternal_starlight:starcore_block" 2>&1) || true
echo "  pickaxe on starcore control: $reply"
grep -q 'Test passed' <<<"$reply" \
    || fail "a pickaxe on starcore_block did not leave it as starcore_block: $reply"

[ "${#CRAFT_FAILURES[@]}" -eq 0 ] \
    || fail "the crafting recipes did not run: ${CRAFT_FAILURES[*]}"
[ "${#SC_FAILURES[@]}" -eq 0 ] \
    || fail "the stonecutting recipe did not run: ${SC_FAILURES[*]}"


status_b=$(chat "/eternal_starlight status 4000 70 -4000")
echo "$status_b"
echo "$status_b" | grep -q "$DIM: 15 biomes" || fail "status failed at a distant position"
echo "$status_b" | grep -qE 'is eternal_starlight:(starlight_forest|starlight_dense_forest|glimmer_scrubland|dark_swamp|icy_sea|grim_shore|starlight_taiga|scarlet_forest|umbral_plains|starlit_sky|warm_shore|starlit_sea|spiral_kelp_forest|lucent_mycelium_isle|starlight_permafrost_forest)' \
    || fail "status answered a biome outside the slice"
[ "$dimension_ok" = 1 ] || fail "the dimension refused a console command"

# The visual frame of the default leg (owner ruling 2026-12-19): the same leg,
# after the assertions, on the renderer ctl screenshot needs. The frame shows
# the mod's own blocks at eye level; it is read back locally against these
# assertions before any visual claim is recorded.
if [ "$SELFTEST" != 1 ]; then
    say "screenshot of the default leg (the mod's blocks, rendered offscreen)"
    SHOT_DIR=${SHOT_DIR:-$SCRATCH/shots}
    mkdir -p "$SHOT_DIR"
    console "execute in $DIM run tp @s 4000 122 -4000" >/dev/null
    ctl wait 5 >/dev/null
    place 3999 121 -3998 eternal_starlight:grimstone
    place 4000 121 -3998 eternal_starlight:nightfall_grass_block
    place 4001 121 -3998 eternal_starlight:twilight_sand
    place 4000 122 -3998 eternal_starlight:eternal_ice
    place 3999 122 -3998 eternal_starlight:deepsilver_block
    place 4001 122 -3998 eternal_starlight:raw_deepsilver_block
    place 3999 123 -3998 eternal_starlight:deepsilver_bars
    place 4001 123 -3998 eternal_starlight:deepsilver_grate
    place 4002 122 -3998 eternal_starlight:starcore_block
    place 4002 123 -3998 eternal_starlight:blazing_starcore_block
    place 4003 122 -3998 eternal_starlight:starcore_light
    ctl look-at-block 4000 121 -3998 >/dev/null
    ctl wait 5 >/dev/null
    shot="$SHOT_DIR/eternal-starlight-blocks.png"
    reply=$(ctl screenshot "$shot" 2>&1) || true
    echo "  screenshot reply: $reply"
    [ -s "$shot" ] || fail "no screenshot was written at $shot: $reply"
    echo "  screenshot written: $shot ($(stat -c %s "$shot") bytes)"
fi

# Checked after the frame so a red cook run still yields its screenshot.
[ "${#COOK_FAILURES[@]}" -eq 0 ] \
    || fail "the cooking recipes did not run: ${COOK_FAILURES[*]}"

ctl quit >/dev/null 2>&1 || true

# ----------------------------------------------------------------- Leg B
if [ -n "$CONTROL_GAME" ]; then
    say "control game: $CONTROL_GAME"
    launch "$CONTROL_GAME" starlight-control
    control_ok=0
    reply=$(console "execute in $DIM run setblock 0 70 0 minecraft:stone" 2>&1)
    echo "$reply"
    if ! grep -qi "unknown dimension" <<<"$reply"; then
        control_ok=1
    fi
    unknown=$(chat "/eternal_starlight status 0 70 0")
    echo "$unknown"
    if [ "$SELFTEST" = 1 ]; then
        ctl quit >/dev/null 2>&1 || true
        # The inverted assertion: the control game must ACCEPT the dimension.
        # It fails against the unmodified game - which is the point, because it
        # proves the default leg's refusal assertion is not vacuous. The
        # "(selftest, must fail)" marker is what the hosted workflow reads to
        # accept this leg's EXIT:1; a non-zero exit elsewhere is retried, never
        # accepted (template-pipeline.yml, the inverted SELFTEST step).
        [ "$control_ok" = 1 ] || fail "SELFTEST: the control game refused the dimension, so the inverted assertion (it must accept) fails as designed (selftest, must fail)"
        fail "SELFTEST: the control game accepted the dimension; that must not happen"
    fi
    [ "$control_ok" = 0 ] || fail "the unmodified game accepted $DIM: the level is not the mod's"
    echo "$unknown" | grep -qE "$DIM: [0-9]+ biomes" && fail "the unmodified game answered the mod's status command"
    ctl quit >/dev/null 2>&1 || true
else
    say "no CONTROL_GAME: the control leg is skipped (not evidence on its own)"
fi

echo "PASS: the Starlight dimension is registered, enterable and generates the slice's blocks"
EXIT_STATUS=0

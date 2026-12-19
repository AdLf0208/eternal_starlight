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
SHARED=$CLONE/ports/_shared/bin/horizon-7ec3f5b
CTL=${CTL:-$SHARED/horizon-ctl}
GAME=${GAME:-}
CONTROL_GAME=${CONTROL_GAME:-}
RES=${RES:-${HORIZON_RES:-/home/adlf/Desktop/horizon/.local/horizon-client/26.3}}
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
fail() { echo "FAIL: $*" >&2; exit 1; }

launch() { # game world
    # A socket per leg: `ctl quit` returns before the server thread has released the
    # old one, and the next leg's launch would be refused ("a game is already
    # listening on …") — this cost a run (2026-11-19).
    SOCK="$SOCK_BASE.$2"
    rm -f "$SOCK"
    ctl launch --game "$1" --world "$2" --seed 20261105 --creative --headless \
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
console "execute in $DIM run tp @s $grim_x 120 $grim_z" >/dev/null
ctl wait 5 >/dev/null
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
console "execute in $DIM run tp @s $icy_x 120 $icy_z" >/dev/null
ctl wait 5 >/dev/null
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
console "execute in $DIM run tp @s $scarlet_x 120 $scarlet_z" >/dev/null
ctl wait 5 >/dev/null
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
console "execute in $DIM run tp @s $umbral_x 120 $umbral_z" >/dev/null
ctl wait 5 >/dev/null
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
console "execute in $DIM run tp @s $taiga_x 120 $taiga_z" >/dev/null
ctl wait 5 >/dev/null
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
console "execute in $DIM run tp @s $starlit_x 120 $starlit_z" >/dev/null
ctl wait 5 >/dev/null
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
console "execute in $DIM run tp @s $warm_x 120 $warm_z" >/dev/null
ctl wait 5 >/dev/null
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
console "execute in $DIM run tp @s $spiral_x 120 $spiral_z" >/dev/null
ctl wait 5 >/dev/null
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
console "execute in $DIM run tp @s $lucent_x 120 $lucent_z" >/dev/null
ctl wait 5 >/dev/null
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
console "execute in $DIM run tp @s $permafrost_x 140 $permafrost_z" >/dev/null
ctl wait 5 >/dev/null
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
ore_dim=minecraft:overworld
overworld_ore=$(ore_count 0 -64 0 15 40 15 minecraft:iron_ore)
ore_dim=$DIM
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
console "execute in $DIM run tp @s $permafrost_x 140 $permafrost_z" >/dev/null
ctl wait 5 >/dev/null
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
for tag in dirt sand animals_spawnable_on smelts_to_glass mushroom_grow_block mangrove_logs_can_grow_through mangrove_roots_can_grow_through; do
    tag_probe "$tag" eternal_starlight:grimstone no
done
tag_probe dirt eternal_starlight:nightfall_grass_block yes
tag_probe sand eternal_starlight:twilight_sand yes
tag_probe animals_spawnable_on eternal_starlight:nightfall_mud yes
tag_probe smelts_to_glass eternal_starlight:twilight_sand yes
tag_probe mushroom_grow_block eternal_starlight:nightfall_grass_block yes
tag_probe mangrove_logs_can_grow_through eternal_starlight:nightfall_mud yes
tag_probe mangrove_roots_can_grow_through eternal_starlight:fantasy_grass_block yes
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

status_b=$(chat "/eternal_starlight status 4000 70 -4000")
echo "$status_b"
echo "$status_b" | grep -q "$DIM: 15 biomes" || fail "status failed at a distant position"
echo "$status_b" | grep -qE 'is eternal_starlight:(starlight_forest|starlight_dense_forest|glimmer_scrubland|dark_swamp|icy_sea|grim_shore|starlight_taiga|scarlet_forest|umbral_plains|starlit_sky|warm_shore|starlit_sea|spiral_kelp_forest|lucent_mycelium_isle|starlight_permafrost_forest)' \
    || fail "status answered a biome outside the slice"
[ "$dimension_ok" = 1 ] || fail "the dimension refused a console command"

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

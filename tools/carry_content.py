#!/usr/bin/env python3
"""Carry slice 1's content out of Eternal Starlight's jar into this package.

The jar is 1.21.1 data; this package targets Minecraft Java 26.3, so every file
that moves is converted with the campaign's own pack-upgrade rules, which live in
the pin's `crates/horizon-port-pack/src/upgrade/` (`settings.rs`, `density.rs`,
`registries.rs`). This tool reimplements the handful of those rules that the
slice needs, in Python, so the carry is auditable and `--check` can prove the
package still matches the jar.

What moves, and why:

* seventeen blocks — the small surface set plus the blocks mining them yields
  and the ore stage's four ores;
* their blockstates, models, textures, item models, loot tables and names;
* fifteen biomes (the slice's) in 26.3's shape;
* the noise settings, its material rule, its one density function and one noise;
* the ore stage: all fourteen `minecraft:ore` configured features, their twenty
  placed features (the upper/lower variants included) and the base-stone tag
  they match.

The world data travels as a **registered server data pack**, `assets/<ns>/datapack/`
(a `pack.mcmeta` + a `data/` tree; `src/lib.rs::add_pack_finders`): a native
package's own `data/` is passive content, and the level's worldgen registry reads
only packs. Only the `horizon/` block declarations stay in the package's `data/`.

Everything else in the jar is recorded as a gap in `notes.md`.

Adapters, each recorded in `ADAPTATIONS` below and in the package's manifest:

* 26.3 noise settings take an eight-field router, a named `material_rule` and no
  aquifers flag; 1.21.1's `initial_density_without_jaggedness` becomes
  `chunk_surface_level`, and the beardifier is added back to `final_density`;
* 1.21.1's `y_clamped_gradient`, `flat_cache` and `cache_2d` density types no
  longer exist (`gradient`, `cache`); noise files take
  `base_octave`/`base_amplitude`;
* the material rule's one Java condition (`eternal_starlight:on_surface`) becomes
  vanilla's `minecraft:above_preliminary_surface`, and its branches for biomes
  outside the slice are pruned (they can never match: those biomes are not in
  the source's `possible_biomes`);
* biomes take mob spawns as an attribute, carvers as an array and colours as hex;
* 1.21.1's item models become 26.3 `assets/<ns>/items/<id>.json`;
* 1.21.1's `configured_feature` files become 26.3's `worldgen/feature` with
  their `config` object unwrapped into the flat 26.3 shape.

`--check` rebuilds everything in memory and compares it with what is committed,
and reports any file in the package that the carry did not produce.
"""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import pathlib
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
JAR = (
    ROOT.parent
    / "_shared/licence-cache/eternalstarlight-0.9.1+1.21.1+neoforge.jar"
)
NS = "eternal_starlight"

#: Where the world data becomes a server data pack. A native package's `data/` is merged as
#: passive content; the level's worldgen registry reads only packs, and this port's generator
#: asks for the feature stage, so `src/lib.rs::add_pack_finders` registers this directory (a
#: `pack.mcmeta` plus a `data/` tree) as an always-active, hidden `ServerData` pack. It lives
#: under `assets/` because the content preparer parses everything under the package's `data/`
#: as content; only the `horizon/` registry declarations stay there.
PACK_ROOT = f"assets/{NS}/datapack"

# The eleven blocks: the slice's surfaces (grimstone is the noise settings'
# default block; the rest come from the material rule, twilight_sand from its
# warm-shore branch, dusted_gravel from its starlit-sea/spiral-kelp-forest
# branch) and the blocks mining them drops. Templates are the vanilla blocks
# the mod's own classes copy (`ESBlocks` `ofFullCopy`), so template behaviour
# matches the original. The last four are the ore stage's ore blocks.
BLOCKS = {
    "grimstone": "minecraft:stone",
    "cobbled_grimstone": "minecraft:cobblestone",
    "nightfall_grass_block": "minecraft:grass_block",
    "nightfall_dirt": "minecraft:dirt",
    "fantasy_grass_block": "minecraft:grass_block",
    "nightfall_mud": "minecraft:mud",
    "packed_nightfall_mud": "minecraft:packed_mud",
    "voidstone": "minecraft:deepslate",
    "cobbled_voidstone": "minecraft:cobbled_deepslate",
    # ESBlocks.java:529 `new ColoredFallingBlock(..., Properties.ofFullCopy(Blocks.SAND))`
    "twilight_sand": "minecraft:sand",
    # ESBlocks.java:541 `new ColoredFallingBlock(..., Properties.ofFullCopy(Blocks.GRAVEL)…)`
    "dusted_gravel": "minecraft:gravel",
    # ESBlocks.java:396 `ofFullCopy(Blocks.STONE).sound(SoundType.GLASS)…`
    "eternal_ice": "minecraft:stone",
    # ESBlocks.java:403 `ofFullCopy(Blocks.DEEPSLATE).sound(SoundType.GLASS)…`
    "haze_ice": "minecraft:deepslate",
    # ESBlocks.java:551 `new ColoredFallingBlock(..., ofFullCopy(Blocks.GRAVEL).mapColor(COLOR_PURPLE))`
    "dimslag": "minecraft:gravel",
    # ESBlocks.java:825 `new Block(...ofFullCopy(Blocks.RAW_IRON_BLOCK).strength(5.0F, 3.5F))`
    "raw_deepsilver_block": "minecraft:raw_iron_block",
    # ESBlocks.java:826 `new Block(...ofFullCopy(Blocks.IRON_BLOCK).strength(5.0F, 3.5F))`
    "deepsilver_block": "minecraft:iron_block",
    # ESBlocks.java:827 `new WaterloggedTransparentBlock(ofFullCopy(Blocks.COPPER_GRATE)
    #   .strength(5.0F, 3.5F).mapColor(MapColor.METAL))`
    "deepsilver_grate": "minecraft:copper_grate",
    # ESBlocks.java:828 `new IronBarsBlock(ofFullCopy(Blocks.IRON_BARS).strength(5.0F, 3.5F))`
    "deepsilver_bars": "minecraft:iron_bars",
    # ESBlocks.java:423 `new StarcoreBlock(ofFullCopy(Blocks.DIAMOND_BLOCK)
    #   .mapColor(MapColor.COLOR_ORANGE).lightLevel(state -> 10))`
    "starcore_block": "minecraft:diamond_block",
    # ESBlocks.java:424 `new BlazingStarcoreBlock(ofFullCopy(Blocks.DIAMOND_BLOCK)
    #   .mapColor(MapColor.COLOR_ORANGE).lightLevel(state -> 12))` - the block the
    # starcore's lava absorb becomes.
    "blazing_starcore_block": "minecraft:diamond_block",
    # ESBlocks.java:425 `new Block(ofFullCopy(Blocks.OCHRE_FROGLIGHT)
    #   .sound(SoundType.STONE).lightLevel(state -> 15))` - what a pickaxe leaves
    # behind when used on a blazing starcore block. The class is a plain Block
    # (no axis state, unlike RotatedPillarBlock's ochre_froglight), so the
    # template is the plain-Block sea_lantern (light 15, strength 0.3) with the
    # jar's stone sound and orange-yellow map colour overridden in
    # BLOCK_PROPERTIES.
    "starcore_light": "minecraft:sea_lantern",
    # ESBlocks.java:366 `new Block(ofFullCopy(Blocks.STONE_BRICKS).lightLevel(state -> 10))`
    "glowing_grimstone": "minecraft:stone_bricks",
    # ESBlocks.java:521 `new NightfallMudBlock(ofFullCopy(Blocks.MUD).lightLevel(state -> 15))`
    "glowing_nightfall_mud": "minecraft:mud",
    # ESBlocks.java:392 `new Block(ofFullCopy(Blocks.DEEPSLATE_BRICKS).mapColor(COLOR_BLACK).lightLevel(state -> 10))`
    "glowing_voidstone": "minecraft:deepslate_bricks",
    # The other nine minecraft:ore configured features' ore states. Templates are
    # the vanilla blocks the mod's classes copy (ESBlocks.java at the upstream
    # clone e5e69cc, read 2026-12-18 and recorded in notes.md).
    # :426-428 `DropExperienceBlock(..., ofFullCopy(COAL_ORE|DEEPSLATE_COAL_ORE))`, light 8/4/3/2
    "grimstone_starcore_ore": "minecraft:coal_ore",
    "voidstone_starcore_ore": "minecraft:deepslate_coal_ore",
    "eternal_ice_starcore_ore": "minecraft:coal_ore",
    "haze_ice_starcore_ore": "minecraft:deepslate_coal_ore",
    # :812-815 `DropExperienceBlock(..., ofFullCopy(DIAMOND_ORE|DEEPSLATE_DIAMOND_ORE))`
    "grimstone_starlit_diamond_ore": "minecraft:diamond_ore",
    "voidstone_starlit_diamond_ore": "minecraft:deepslate_diamond_ore",
    "eternal_ice_starlit_diamond_ore": "minecraft:diamond_ore",
    "haze_ice_starlit_diamond_ore": "minecraft:deepslate_diamond_ore",
    # :819-824 `Block(ofFullCopy(COAL_ORE|DEEPSLATE_COAL_ORE|MUD|PACKED_MUD))`
    "grimstone_deepsilver_ore": "minecraft:coal_ore",
    "voidstone_deepsilver_ore": "minecraft:deepslate_coal_ore",
    "eternal_ice_deepsilver_ore": "minecraft:coal_ore",
    "haze_ice_deepsilver_ore": "minecraft:deepslate_coal_ore",
    "nightfall_mud_deepsilver_ore": "minecraft:mud",
    "packed_nightfall_mud_deepsilver_ore": "minecraft:packed_mud",
    # :833-836 `DropExperienceBlock(..., ofFullCopy(COAL_ORE|DEEPSLATE_COAL_ORE|MUD|PACKED_MUD))`
    "grimstone_malarite_ore": "minecraft:coal_ore",
    "voidstone_malarite_ore": "minecraft:deepslate_coal_ore",
    "nightfall_mud_malarite_ore": "minecraft:mud",
    "packed_nightfall_mud_malarite_ore": "minecraft:packed_mud",
    # :872-875 `DropExperienceBlock(..., ofFullCopy(COAL_ORE|DEEPSLATE_COAL_ORE))`
    "grimstone_saltpeter_ore": "minecraft:coal_ore",
    "voidstone_saltpeter_ore": "minecraft:deepslate_coal_ore",
    "eternal_ice_saltpeter_ore": "minecraft:coal_ore",
    "haze_ice_saltpeter_ore": "minecraft:deepslate_coal_ore",
    # :911-914 `RedStoneOreBlock(ofFullCopy(REDSTONE_ORE|DEEPSLATE_REDSTONE_ORE))`
    # and `Block(ofFullCopy(COAL_ORE|DEEPSLATE_COAL_ORE))` for the ice two
    "grimstone_redstone_ore": "minecraft:redstone_ore",
    "voidstone_redstone_ore": "minecraft:deepslate_redstone_ore",
    "eternal_ice_redstone_ore": "minecraft:coal_ore",
    "haze_ice_redstone_ore": "minecraft:deepslate_coal_ore",
}

# The mod's own light-level overrides (`lightLevel(...)`), by block. The ice
# family's SoundType.GLASS and MapColor.ICE are carried (ICE_FAMILY below); the
# other map-colour overrides (dimslag purple, glowing_voidstone black) are not:
# the declaration's map_color is an id into the engine's colour table and the
# template's colour is the honest default; notes.md records it. The mud ores'
# explicit strength is carried too (it changes mining).
BLOCK_LIGHT = {
    "glowing_grimstone": 10,
    "glowing_nightfall_mud": 15,
    "glowing_voidstone": 10,
    "grimstone_starcore_ore": 8,
    "voidstone_starcore_ore": 4,
    "eternal_ice_starcore_ore": 3,
    "haze_ice_starcore_ore": 2,
    # ESBlocks.java:423 `.lightLevel(state -> 10)`
    "starcore_block": 10,
    # ESBlocks.java:424 `.lightLevel(state -> 12)`
    "blazing_starcore_block": 12,
    # ESBlocks.java:425 `.lightLevel(state -> 15)`
    "starcore_light": 15,
}

# The ore-stage resource items the ore loot tables drop, and the secondary
# items `dimslag`/`dusted_gravel` roll for. All eight are plain
# `new Item(new Item.Properties())` (ESItems.java at the upstream clone
# e5e69cc: starcore :329, dusted_shard :450, starlit_diamond :753,
# raw_deepsilver :781, deepsilver_nugget :783, malarite :841,
# saltpeter_powder :979, oxidized_golem_steel_nugget :1266): no components,
# stack 64, common rarity, so the declaration copies vanilla's plain stick
# item.
ITEMS = {
    "raw_deepsilver": "minecraft:stick",
    "malarite": "minecraft:stick",
    "saltpeter_powder": "minecraft:stick",
    "starcore": "minecraft:stick",
    "starlit_diamond": "minecraft:stick",
    "deepsilver_nugget": "minecraft:stick",
    "oxidized_golem_steel_nugget": "minecraft:stick",
    "dusted_shard": "minecraft:stick",
    # ESItems.java:782 `new Item(new Item.Properties())` (the material family's ingot).
    "deepsilver_ingot": "minecraft:stick",
}

# The mod's sound and map-colour overrides on the ice family (ESBlocks.java at
# the upstream clone e5e69cc): eternal_ice :396 and haze_ice :403 are
# `ofFullCopy(...).sound(SoundType.GLASS).mapColor(MapColor.ICE)`, and so are
# their ten ores (428/429 starcore, 814/815 starlit diamond, 821/822
# deepsilver, 874/875 saltpeter, 913/914 redstone). `sounds` names a vanilla
# block with the same SoundType; `map_color` is MapColor.ICE's id - the
# engine's MAP_COLORS[5] is 0xA0A0FF, the colour MapColor.ICE carries.
ICE_FAMILY = {
    "eternal_ice",
    "haze_ice",
    "eternal_ice_deepsilver_ore",
    "haze_ice_deepsilver_ore",
    "eternal_ice_starcore_ore",
    "haze_ice_starcore_ore",
    "eternal_ice_starlit_diamond_ore",
    "haze_ice_starlit_diamond_ore",
    "eternal_ice_saltpeter_ore",
    "haze_ice_saltpeter_ore",
    "eternal_ice_redstone_ore",
    "haze_ice_redstone_ore",
}
ICE_SOUND = "minecraft:glass"
ICE_MAP_COLOR = 5

# Declarations whose mod class overrides the template's gameplay numbers:
# `strength(3.0F)` on the mud ores, `strength(4.0F)` on the packed-mud ones,
# each with `requiresCorrectToolForDrops()` (ESBlocks.java:823-824, :835-836).
BLOCK_PROPERTIES = {
    "nightfall_mud_deepsilver_ore": {
        "hardness": 3.0,
        "explosion_resistance": 3.0,
        "requires_tool": True,
    },
    "packed_nightfall_mud_deepsilver_ore": {
        "hardness": 4.0,
        "explosion_resistance": 4.0,
        "requires_tool": True,
    },
    "nightfall_mud_malarite_ore": {
        "hardness": 3.0,
        "explosion_resistance": 3.0,
        "requires_tool": True,
    },
    "packed_nightfall_mud_malarite_ore": {
        "hardness": 4.0,
        "explosion_resistance": 4.0,
        "requires_tool": True,
    },
    # ESBlocks.java:825-826 `.strength(5.0F, 3.5F)`: iron/raw-iron templates already
    # require a correct tool, so only the two numbers are overridden.
    "deepsilver_block": {
        "hardness": 5.0,
        "explosion_resistance": 3.5,
    },
    "raw_deepsilver_block": {
        "hardness": 5.0,
        "explosion_resistance": 3.5,
    },
    # ESBlocks.java:827-828: the grate and the bars are `strength(5.0F, 3.5F)` too
    # (their templates already require a correct tool). The grate also overrides
    # copper's map colour with MapColor.METAL (id 6 in the pin's palette,
    # MAP_COLORS[6] = 0xA7A7A7); the bars template is already metal.
    "deepsilver_grate": {
        "hardness": 5.0,
        "explosion_resistance": 3.5,
        "map_color": 6,
    },
    "deepsilver_bars": {
        "hardness": 5.0,
        "explosion_resistance": 3.5,
    },
    # ESBlocks.java:423: `.mapColor(MapColor.COLOR_ORANGE)` over the diamond block's
    # own colour. MAP_COLORS[15] is 0xD87F33, the colour MapColor.COLOR_ORANGE carries
    # (horizon-items/src/blocks.rs). The strength stays the template's (5.0 / 6.0).
    "starcore_block": {
        "map_color": 15,
    },
    # ESBlocks.java:424: same diamond-block copy and MapColor.COLOR_ORANGE.
    "blazing_starcore_block": {
        "map_color": 15,
    },
    # ESBlocks.java:425: `ofFullCopy(Blocks.OCHRE_FROGLIGHT).sound(SoundType.STONE)`:
    # froglight's MapColor.COLOR_YELLOW is palette 18, and the stone sound is the
    # one override the plain-Block sea_lantern template does not carry itself.
    "starcore_light": {
        "sounds": "minecraft:stone",
        "map_color": 18,
    },
}

# The ore stage: every `minecraft:ore` configured feature the jar has, and
# every placed feature that runs one (the upper/lower variants of the six deep
# ores included). Their targets are blocks or tags this package carries, so the
# pin's vanilla ore decoder expresses them all; the states they write are in
# BLOCKS above (or already carried: nightfall_dirt, twilight_sand, and the
# vanilla stone/deepslate two).
ORE_CONFIGURED = [
    "deepsilver_ore",
    "deepslate_ore",
    "dimslag_ore",
    "glowing_grimstone_ore",
    "glowing_nightfall_mud_ore",
    "glowing_voidstone_ore",
    "malarite_ore",
    "nightfall_dirt_ore",
    "redstone_ore",
    "saltpeter_ore",
    "sand_ore",
    "starcore_ore",
    "starlit_diamond_ore",
    "stone_ore",
]
ORE_PLACED = [
    "deepslate_ore",
    "dimslag_ore",
    "glowing_grimstone_ore",
    "glowing_nightfall_mud_ore",
    "glowing_voidstone_ore",
    "lower_deepsilver_ore",
    "lower_malarite_ore",
    "lower_redstone_ore",
    "lower_saltpeter_ore",
    "lower_starcore_ore",
    "lower_starlit_diamond_ore",
    "nightfall_dirt_ore",
    "sand_ore",
    "stone_ore",
    "upper_deepsilver_ore",
    "upper_malarite_ore",
    "upper_redstone_ore",
    "upper_saltpeter_ore",
    "upper_starcore_ore",
    "upper_starlit_diamond_ore",
]

# The slice's biomes, in the source's `possible_biomes` order. ether_river and
# shimmer_river are not here: they have no parameter rows (the source's
# `rivers` density lookup selects them) and this port does not carry that
# lookup; notes.md records the gap.
BIOMES = [
    "starlight_forest",
    "starlight_dense_forest",
    "glimmer_scrubland",
    "dark_swamp",
    "icy_sea",
    "grim_shore",
    "starlight_taiga",
    "scarlet_forest",
    "umbral_plains",
    "starlit_sky",
    "warm_shore",
    "starlit_sea",
    "spiral_kelp_forest",
    "lucent_mycelium_isle",
    "starlight_permafrost_forest",
]

# Vanilla placed features a carried biome names; kept only if 26.3 still has them.
VANILLA_FEATURES = {
    "minecraft:freeze_top_layer",
    "minecraft:patch_grass_savanna",
    "minecraft:patch_tall_grass",
}

ADAPTATIONS = [
    "blocks: declarations use the vanilla template the mod's class copies",
    "blocks: the mod's lightLevel overrides carried as properties.light; the ice family's SoundType.GLASS and MapColor.ICE as properties.sounds/map_color; other mapColor overrides not (the declaration takes an id, the template's colour is kept)",
    "items: the eight carried items (the five ore resources and dimslag/dusted_gravel's three bonus drops) as plain items (template minecraft:stick: no components, stack 64), with their models, textures and names",
    "loot: the jar's own structure kept (alternatives, set_count/apply_bonus ore_drops/explosion_decay); 26.3's loot upgrade applied (condition->type, conditions->condition, functions->modifier, function->type) and its silk-touch match_tool condition becomes the pin predicate minecraft:tool/can_silk_touch (the pin reads only predicate.items)",
    "loot: a leaf naming a mod item outside the slice is pruned; every item of the ore and bonus tables is carried, so no leaf of them is pruned (dimslag keeps table_bonus -> [random_chance oxidized nugget, deepsilver nugget], dusted_gravel its shard)",
    "assets: textures and models verbatim (a texture's .png.mcmeta with it); 1.21.1 item models become 26.3 assets/<ns>/items/<id>.json",
    "biomes: spawners/spawn_costs -> minecraft:gameplay/natural_mob_spawns; carvers -> array; colours -> hex",
    "biomes: mod spawners (Java entity types) dropped; mod feature entries dropped (Java feature types) except the ore stage's carried placed features",
    "features: 1.21.1 worldgen/configured_feature -> 26.3 worldgen/feature; the `config` object unwrapped into the flattened 26.3 shape; block states by id",
    "tags: base_stone_starlight keeps vanilla and carried blocks only (radianite is outside the slice, and a missing required entry drops the whole tag)",
    "heightmap tags: the mod's blocks join minecraft:blocks_motion_in_heightmap and _no_leaves - a block outside them is air to OCEAN_FLOOR/MOTION_BLOCKING, so the ore stage's floor precheck and freeze_top_layer saw an empty column (measured at 7ec3f5b: OCEAN_FLOOR 27 where the surface is 64; not from the jar, a campaign fix)",
    "mining tags: the jar's mineable/<tool> and needs_*_tool entries for the carried blocks only - a carried block outside them is in no mineable tag, so no tool is correct for it and a requiresCorrectToolForDrops block drops nothing (measured at 7ec3f5b: a diamond pickaxe on the ores took 306 ticks and dropped nothing)",
    "vanilla tags: the jar's dirt/sand/animals_spawnable_on/smelts_to_glass/mushroom_grow_block/mangrove_* entries for the carried blocks only, in the passive tree like the mining tags (the level's survival rules read the game's own tags; a missing required entry drops the whole tag)",
    "noise settings: eight-field 26.3 router, named material_rule, no aquifers",
    "noise settings: temperature/vegetation inline shifted_noise -> minecraft:overworld/temperature|vegetation",
    "material rule: eternal_starlight:on_surface -> minecraft:above_preliminary_surface",
    "material rule: branches for biomes outside the slice pruned",
    "density: y_clamped_gradient -> gradient; flat_cache/cache_2d -> cache; argument1/2 -> left/right",
    "noise: firstOctave/amplitudes -> base_octave/base_amplitude",
]

def jar() -> zipfile.ZipFile:
    return zipfile.ZipFile(JAR)


def read(archive: zipfile.ZipFile, path: str) -> bytes:
    return archive.read(path)


def load(archive: zipfile.ZipFile, path: str) -> dict:
    return json.loads(read(archive, path))


def dump(value) -> bytes:
    return (json.dumps(value, indent=2, sort_keys=False) + "\n").encode()


def hex_color(value: int) -> str:
    return f"#{value & 0xFFFFFF:06x}"


def state(value):
    """1.21.1 `{"Name": .., "Properties": {..}}` in 26.3's form."""
    if isinstance(value, dict) and isinstance(value.get("Name"), str):
        properties = value.get("Properties") or {}
        if properties:
            return {"id": value["Name"], "properties": properties}
        return value["Name"]
    return value


def states(value):
    if isinstance(value, dict):
        converted = state(value)
        if converted is not value:
            return converted
        return {k: states(v) for k, v in value.items()}
    if isinstance(value, list):
        return [states(v) for v in value]
    return value


def density(value, report: list[str]):
    """A 1.21.1 density function in 26.3's form (the upgrade tool's rules)."""
    if isinstance(value, (int, float)):
        return value
    if isinstance(value, str):
        return value
    if not isinstance(value, dict):
        return value
    kind = value.get("type")
    if kind is None:
        return {k: density(v, report) for k, v in value.items()}
    name = kind.split(":")[-1]
    if name in ("add", "mul", "min", "max"):
        return {
            "type": kind,
            "left": density(value["argument1"], report),
            "right": density(value["argument2"], report),
        }
    if name in ("abs", "square", "cube", "half_negative", "quarter_negative", "squeeze"):
        return {"type": kind, "input": density(value["argument"], report)}
    if name == "y_clamped_gradient":
        return {
            "type": "minecraft:gradient",
            "axis": "y",
            "from_coordinate": value["from_y"],
            "to_coordinate": value["to_y"],
            "from_value": value["from_value"],
            "to_value": value["to_value"],
        }
    if name in ("flat_cache", "cache_2d", "cache_once"):
        report.append(f"density: {name} -> cache")
        return {"type": "minecraft:cache", "input": density(value["argument"], report)}
    if name == "noise":
        return {k: v for k, v in value.items()}
    return {k: density(v, report) if k != "type" else v for k, v in value.items()}


def biome(name: str, report: list[str]) -> dict:
    source = load(jar(), f"data/{NS}/worldgen/biome/{name}.json")
    effects = source.get("effects", {})
    attributes = {
        "minecraft:gameplay/natural_mob_spawns": {
            "argument": {"spawn_costs": {}, "spawns_by_category": {}},
            "modifier": "overlay",
        }
    }
    for key, attribute in (
        ("sky_color", "minecraft:visual/sky_color"),
        ("fog_color", "minecraft:visual/fog_color"),
        ("water_fog_color", "minecraft:visual/water_fog_color"),
    ):
        if key in effects:
            attributes[attribute] = hex_color(effects[key])
    kept = {}
    for key in ("water_color", "foliage_color", "grass_color", "dry_foliage_color"):
        if key in effects:
            kept[key] = hex_color(effects[key])
    features = []
    dropped = 0
    kept = 0
    # The carried ore placed features are the one mod feature family the pin
    # can express (vanilla placements, carried blocks), so their step entries
    # are kept; every other mod feature entry is a Java type and drops.
    carried_features = {f"{NS}:{name}" for name in ORE_PLACED}
    for step in source.get("features", []):
        entries = []
        for feature in step:
            if feature in VANILLA_FEATURES or feature in carried_features:
                entries.append(feature)
                kept += 1
            else:
                dropped += 1
        features.append(entries)
    report.append(f"biome {name}: {dropped} mod feature entries dropped, {kept} kept")
    report.append(f"biome {name}: mod spawners dropped (Java entity types)")
    return {
        "attributes": attributes,
        "carvers": ["minecraft:cave"],
        "downfall": source.get("downfall", 0.5),
        "effects": kept,
        "features": features,
        "has_precipitation": source.get("has_precipitation", True),
        "temperature": source.get("temperature", 0.8),
    }


def material_rule(report: list[str]) -> dict:
    source = load(jar(), f"data/{NS}/worldgen/noise_settings/starlight.json")
    rule = states(source["surface_rule"])
    sequence = rule["sequence"]
    bedrock = sequence[0]
    bands = sequence[4]
    voidstone = sequence[5]
    # The permafrost branch (sequence[3]) names starlight_permafrost_forest and
    # permafrost_peaks; only the first is carried, so its biome_is list keeps
    # exactly that name (the same prune as every other branch keeps). Its
    # block sequence is the jar's own: haze ice over the absolute 0..=8 floor,
    # eternal ice for the rest of the column the surface section did not take.
    permafrost = sequence[3]
    permafrost["if_true"]["biome_is"] = [
        name for name in permafrost["if_true"]["biome_is"]
        if name in {f"{NS}:{biome}" for biome in BIOMES}
    ]
    report.append("material rule: abyss, sea and desert branches pruned; twilight-sand branch kept for warm_shore, dusted-gravel for starlit_sea and spiral_kelp_forest, permafrost for starlight_permafrost_forest")
    report.append("material rule: eternal_starlight:on_surface -> above_preliminary_surface")

    def block(name: str) -> dict:
        return {"type": "minecraft:block", "result_state": f"{NS}:{name}"}

    def water() -> dict:
        return {
            "type": "minecraft:water",
            "offset": 0,
            "surface_depth_multiplier": 0,
            "add_stone_depth": False,
        }

    def condition(if_true: dict, then_run: dict) -> dict:
        return {"type": "minecraft:condition", "if_true": if_true, "then_run": then_run}

    def swamp() -> dict:
        return {"type": "minecraft:biome", "biome_is": f"{NS}:dark_swamp"}

    # The jar's twilight-sand branch names crystallized_desert, shimmer_river,
    # ether_river and warm_shore; only warm_shore is carried, so the condition
    # keeps exactly that name (the same prune as every other branch).
    def sand() -> dict:
        return {"type": "minecraft:biome", "biome_is": f"{NS}:warm_shore"}

    # The jar's dusted-gravel condition names starlit_sea, spiral_kelp_forest
    # (top and filler) and lush_shallow_sea (filler); the first two are
    # carried, so the condition keeps exactly those names.
    def dusted() -> dict:
        return {
            "type": "minecraft:biome",
            "biome_is": [f"{NS}:starlit_sea", f"{NS}:spiral_kelp_forest"],
        }

    top = condition(
        {"type": "minecraft:stone_depth", "offset": 0, "add_surface_depth": False,
         "secondary_depth_range": 0, "surface_type": "floor"},
        {"type": "minecraft:sequence", "sequence": [
            condition(dusted(), block("dusted_gravel")),
            condition(
                water(),
                {"type": "minecraft:sequence", "sequence": [
                    condition(sand(), block("twilight_sand")),
                    condition(swamp(), block("fantasy_grass_block")),
                    block("nightfall_grass_block"),
                ]},
            ),
        ]},
    )
    filler = condition(
        {"type": "minecraft:stone_depth", "offset": 0, "add_surface_depth": True,
         "secondary_depth_range": 0, "surface_type": "floor"},
        {"type": "minecraft:sequence", "sequence": [
            condition(sand(), block("twilight_sand")),
            condition(dusted(), block("dusted_gravel")),
            condition(swamp(), block("nightfall_mud")),
            block("nightfall_dirt"),
        ]},
    )
    surface = condition(
        {
            "type": "minecraft:not",
            "invert": {"type": "minecraft:biome", "biome_is": f"{NS}:grim_shore"},
        },
        condition({"type": "minecraft:above_preliminary_surface"},
                  {"type": "minecraft:sequence", "sequence": [top, filler]}),
    )
    report.append("material rule: not biome_is(grim_shore, solaris_isles) -> not biome_is(grim_shore) (solaris_isles outside the slice)")
    report.append("material rule: dusted-gravel branch kept for starlit_sea and spiral_kelp_forest (lush_shallow_sea outside the slice)")
    return {
        "type": "minecraft:sequence",
        "sequence": [bedrock, surface, permafrost, bands, voidstone],
    }


def noise_settings(report: list[str]) -> dict:
    source = load(jar(), f"data/{NS}/worldgen/noise_settings/starlight.json")
    router = source["noise_router"]
    settings = {
        "default_block": state(source["default_block"]),
        "default_fluid": state(source["default_fluid"]),
        "disable_mob_generation": bool(source.get("disable_mob_generation", False)),
        "legacy_random_source": bool(source.get("legacy_random_source", False)),
        "material_rule": f"{NS}:starlight",
        "noise": {"height": source["noise"]["height"], "min_y": source["noise"]["min_y"]},
        "noise_router": {
            "temperature": "minecraft:overworld/temperature",
            "vegetation": "minecraft:overworld/vegetation",
            "continents": density(router["continents"], report),
            "erosion": density(router["erosion"], report),
            "depth": density(router["depth"], report),
            "ridges": density(router["ridges"], report),
            "chunk_surface_level": {
                "type": "minecraft:interpolated",
                "cell_size_xz": 16,
                "cell_size_y": 1,
                "input": density(router["initial_density_without_jaggedness"], report),
            },
            "final_density": {
                "type": "minecraft:add",
                "left": density(router["final_density"], report),
                "right": {"type": "minecraft:beardifier"},
            },
        },
        "sea_level": source["sea_level"],
        "spawn_target": [
            {
                "minecraft:overworld/temperature": point["temperature"],
                "minecraft:overworld/vegetation": point["humidity"],
                "minecraft:overworld/continents": point["continentalness"],
                "minecraft:overworld/erosion": point["erosion"],
                "minecraft:overworld/ridges": point["weirdness"],
            }
            for point in source["spawn_target"]
        ],
    }
    report.append("noise settings: aquifers dropped (1.21.1 disabled them)")
    report.append("noise settings: ore veins dropped (1.21.1 disabled them)")
    return settings


def density_function(report: list[str]) -> dict:
    source = load(jar(), f"data/{NS}/worldgen/density_function/depth.json")
    return density(source, report)


def noise(report: list[str]) -> dict:
    source = load(jar(), f"data/{NS}/worldgen/noise/depth_offset.json")
    amplitudes = source["amplitudes"]
    report.append("noise: firstOctave/amplitudes -> base_octave/base_amplitude")
    result = {
        "base_amplitude": amplitudes[0],
        "base_octave": source["firstOctave"],
    }
    if len(amplitudes) > 1:
        result["octave_count"] = len(amplitudes)
        result["amplitude_modifiers"] = [
            a / amplitudes[0] for a in amplitudes[1:]
        ]
    return result


# The vanilla mining tags the jar's blocks join. A carried block outside them is
# in no mineable tag, so no tool is correct for it: a `requiresCorrectToolForDrops`
# block then never drops and awards no experience (measured: a diamond pickaxe on
# the ores took 306 ticks and dropped nothing). Entries naming blocks outside the
# slice are dropped, as in base_stone_tag (a missing required entry drops the tag).
MINING_TAGS = (
    "mineable/axe",
    "mineable/hoe",
    "mineable/pickaxe",
    "mineable/shovel",
    "needs_diamond_tool",
    "needs_iron_tool",
    "needs_stone_tool",
)

#: Entries the jar's own mining tags are missing for carried blocks (campaign
#: fix, not the jar's). A block that copies a vanilla block requiring a correct
#: tool but joins no `mineable/<tool>` tag has no correct tool, so it drops
#: nothing (measured on the ores in 0.2.21: 306 ticks, the by-hand time, and no
#: drops). `raw_deepsilver_block` copies `minecraft:raw_iron_block` - whose
#: vanilla tags are pickaxe + stone tool - and the jar tags it nowhere.
MINING_TAG_EXTRAS = {
    "mineable/pickaxe": ("raw_deepsilver_block",),
    "needs_stone_tool": ("raw_deepsilver_block",),
}

#: The jar's other vanilla block tags the carried blocks join: the behaviour tags
#: the game reads (`dirt` and `sand` through `substrate_overworld`/
#: `supports_cactus`, the rest directly). Measured at 7ec3f5b: the level's
#: survival rules read the game's own tags (passive, like the mining tags), so
#: they stay in the package's tree rather than the world pack.
VANILLA_TAGS = (
    "dirt",
    "sand",
    "animals_spawnable_on",
    "smelts_to_glass",
    "mushroom_grow_block",
    "mangrove_logs_can_grow_through",
    "mangrove_roots_can_grow_through",
    "beacon_base_blocks",
)


def filtered_vanilla_tag(tag: str, report: list[str], label: str) -> dict | None:
    """One vanilla block tag of the jar, filtered to what the package carries.

    A required entry naming a block the game does not have makes the whole tag
    fail to load (the pin's `build_tags` drops it with a warning), so entries
    outside the slice are pruned; vanilla entries are kept (the game merges).
    """
    path = f"data/minecraft/tags/block/{tag}.json"
    try:
        source = load(jar(), path)
    except KeyError:
        return None
    kept = []
    dropped = 0
    for value in source["values"]:
        if isinstance(value, str) and value.startswith(f"{NS}:"):
            if value.split(":", 1)[1] in BLOCKS:
                kept.append(value)
            else:
                dropped += 1
        else:
            kept.append(value)
    for extra in MINING_TAG_EXTRAS.get(tag, ()):
        named = f"{NS}:{extra}"
        if named not in kept:
            kept.append(named)
            report.append(
                f"mining tag {tag}: {named} added (campaign fix: the jar ships no "
                "entry, so the block would drop nothing)"
            )
    if not kept:
        return None
    report.append(
        f"{label} {tag}: {len(kept)} carried entries, {dropped} outside the slice pruned"
    )
    return {"values": kept}


def mining_tags(report: list[str]) -> dict[str, dict]:
    """The jar's mining-tag entries for the carried blocks, one tag file each."""
    tags = {}
    for tag in MINING_TAGS:
        filtered = filtered_vanilla_tag(tag, report, "mining tag")
        if filtered is not None:
            tags[f"data/minecraft/tags/block/{tag}.json"] = filtered
    return tags


def vanilla_tags(report: list[str]) -> dict[str, dict]:
    """The jar's other vanilla block tags for the carried blocks, one file each."""
    tags = {}
    for tag in VANILLA_TAGS:
        filtered = filtered_vanilla_tag(tag, report, "vanilla tag")
        if filtered is not None:
            tags[f"data/minecraft/tags/block/{tag}.json"] = filtered
    return tags


def base_stone_tag(report: list[str]) -> dict:
    """The base-stone block tag dimslag's ore matches, pruned to what the package has.

    A required tag entry naming a block the game does not have makes the whole
    tag fail to load (the pin's `build_tags` drops it with a warning), and
    dimslag's `tag_match` target would then match nothing. `radianite` is
    outside this slice; every other entry is vanilla (`stone`, `deepslate`) or
    carried.
    """
    source = load(jar(), f"data/{NS}/tags/block/base_stone_starlight.json")
    values = []
    dropped = []
    for value in source["values"]:
        name = value if isinstance(value, str) else value.get("id", "")
        if name.startswith(f"{NS}:") and name.split(":", 1)[1] not in BLOCKS:
            dropped.append(name)
            continue
        values.append(value)
    report.append(
        "tag base_stone_starlight: " + ", ".join(dropped) + " pruned (outside the slice)"
    )
    return {"values": values}


def feature(name: str, report: list[str]) -> dict:
    """A 1.21.1 configured feature in 26.3's form.

    26.3's feature codec is flat: the 1.21.1 `config` object's fields sit beside
    `type`, and block states are ids (`{"id": ..., "properties": ...}` or a bare
    id), which `states` converts. Nothing else of these five changes: their
    target predicates (`minecraft:block_match`, `minecraft:tag_match`) and their
    numeric fields have the same names at 26.3.
    """
    source = load(jar(), f"data/{NS}/worldgen/configured_feature/{name}.json")
    result = {}
    for key, value in source.items():
        if key == "config":
            result.update(value)
        else:
            result[key] = value
    report.append(f"feature {name}: config unwrapped (26.3's flat shape)")
    return states(result)


def placed_feature(name: str) -> dict:
    """A 1.21.1 placed feature: 26.3 keeps the shape.

    `count`, `in_square`, `height_range` (`above_bottom`/`below_top`/`absolute`
    anchors) and `biome` all decode at this pin (`horizon-world/.../placement.rs`).
    """
    return states(load(jar(), f"data/{NS}/worldgen/placed_feature/{name}.json"))


#: The cooking recipe types a furnace (smelting, campfire, smoker) or a blast
#: furnace runs; every other recipe type of the jar names items or machines the
#: package does not carry.
COOKING_TYPES = ("minecraft:smelting", "minecraft:blasting")


def cooking_recipes(archive: zipfile.ZipFile, report: list[str]) -> dict[str, bytes]:
    """The jar's cooking recipes whose every named id this package carries.

    A recipe naming an id the package does not declare is dead data: the recipe
    would load and never craft. The ingredient is the one field in 1.21.1's shape
    that 26.3 no longer reads: `{"item": id}` becomes the bare id string (the
    pin's ingredient parser reads a string, a string list or a typed object;
    a plain object without `type` fails the file). A recipe whose ingredient is
    a tag is skipped: its members are resolved by the game, not visible here.
    """
    carried = {f"{NS}:{name}" for name in (*BLOCKS, *ITEMS)}
    out: dict[str, bytes] = {}
    skipped = 0
    for path in sorted(archive.namelist()):
        if not path.startswith(f"data/{NS}/recipe/") or not path.endswith(".json"):
            continue
        data = load(archive, path)
        if data.get("type") not in COOKING_TYPES:
            continue
        names: set[str] = set()
        tagged = False

        def walk(value) -> None:
            nonlocal tagged
            if isinstance(value, dict):
                for key, inner in value.items():
                    if key in ("item", "id") and isinstance(inner, str):
                        names.add(inner)
                    elif key == "tag":
                        tagged = True
                    else:
                        walk(inner)
            elif isinstance(value, list):
                for inner in value:
                    walk(inner)

        walk(data.get("ingredient"))
        walk(data.get("result"))
        if tagged or {n for n in names if n.startswith(f"{NS}:")} - carried:
            skipped += 1
            continue
        ingredient = data.get("ingredient")
        if isinstance(ingredient, dict) and set(ingredient) == {"item"}:
            data["ingredient"] = ingredient["item"]
        out[path] = dump(data)
    report.append(
        f"recipes: {len(out)} cooking recipes carried (input and output declared); "
        f"{skipped} skipped (a tag or an id outside the slice)"
    )
    return out


#: The crafting-table recipe types 26.3 reads with the same shape (the ingredient
#: conversion aside), and the stonecutter's type, whose single `ingredient` is the
#: same 1.21.1 object. Every other type names a machine or a modded serializer.
CRAFTING_TYPES = (
    "minecraft:crafting_shaped",
    "minecraft:crafting_shapeless",
    "minecraft:stonecutting",
)

#: The jar's common item tags the package carries for its own items: the
#: `c:ingots/deepsilver` tag the shaped recipes (bucket, cauldron, shears, shield)
#: key on. NeoForge would provide it in a modded game; the jar ships it itself.
COMMON_ITEM_TAGS = ("c:ingots/deepsilver",)


def crafting_recipes(archive: zipfile.ZipFile, report: list[str]) -> dict[str, bytes]:
    """The jar's crafting-table and stonecutter recipes whose every named id and tag resolves.

    A recipe is dead data when its result is an item the package does not have,
    or when a key can never match: a mod id outside the carried set, or a tag no
    data source provides. `c:ingots/deepsilver` is carried ([`COMMON_ITEM_TAGS`])
    and `minecraft:*` item tags are the game's own; `c:rods/wooden` is neither
    (the jar ships no such tag and vanilla has no `c:` namespace), so the
    tripwire hook recipe is skipped - notes.md records the gap.

    The ingredient conversion is 26.3's: 1.21.1's `{"item": id}` is the bare id
    and `{"tag": tag}` is `"#tag"` (the pin's ingredient parser reads a string,
    a string list or a typed object, and a tag is the `#`-prefixed string).
    A stonecutting recipe has one `ingredient` instead of a `key`/`ingredients`.
    """
    carried = {f"{NS}:{name}" for name in (*BLOCKS, *ITEMS)}
    tags = set(COMMON_ITEM_TAGS)
    out: dict[str, bytes] = {}
    skipped = 0
    for path in sorted(archive.namelist()):
        if not path.startswith(f"data/{NS}/recipe/") or not path.endswith(".json"):
            continue
        data = load(archive, path)
        if data.get("type") not in CRAFTING_TYPES:
            continue
        result = data.get("result", {})
        result_id = result.get("id", "")
        resolvable = not result_id.startswith(f"{NS}:") or result_id in carried

        def entry(value) -> object:
            nonlocal resolvable
            if not isinstance(value, dict):
                resolvable = False
                return value
            if set(value) == {"item"}:
                item = value["item"]
                if item.startswith(f"{NS}:") and item not in carried:
                    resolvable = False
                return item
            if set(value) == {"tag"}:
                tag = value["tag"]
                if tag not in tags and not tag.startswith("minecraft:"):
                    resolvable = False
                return f"#{tag}"
            resolvable = False
            return value

        if "key" in data:
            data["key"] = {key: entry(value) for key, value in data["key"].items()}
        if "ingredients" in data:
            data["ingredients"] = [entry(value) for value in data["ingredients"]]
        if "ingredient" in data:
            # The stonecutter's single ingredient; the same 1.21.1 object.
            data["ingredient"] = entry(data["ingredient"])
        if not resolvable:
            skipped += 1
            continue
        out[path] = dump(data)
    report.append(
        f"recipes: {len(out)} crafting recipes carried (result and every ingredient "
        f"resolvable); {skipped} skipped"
    )
    return out


def common_item_tags(report: list[str]) -> dict[str, dict]:
    """The jar's common item tags for carried items, one file each."""
    tags = {}
    for tag in COMMON_ITEM_TAGS:
        namespace, name = tag.split(":", 1)
        source = load(jar(), f"data/{namespace}/tags/item/{name}.json")
        values = []
        for value in source["values"]:
            named = value if isinstance(value, str) else value.get("id", "")
            if named.startswith(f"{NS}:") and named.split(":", 1)[1] not in ITEMS:
                report.append(f"tag {tag}: {named} pruned (outside the slice)")
                continue
            values.append(value)
        tags[f"data/{namespace}/tags/item/{name}.json"] = {"values": values}
    return tags


def loot(name: str, archive: zipfile.ZipFile, report: list[str]) -> dict:
    """The jar's block loot table, carried in 26.3's shape.

    The jar's own structure is kept (alternatives, conditions, the
    set_count/apply_bonus/explosion_decay modifiers - the server loot engine
    reads all of them at this pin). The conversions are the pin's own loot
    upgrade rules (`horizon-port-pack` `carry.rs`: `upgrade_loot` /
    `upgrade_condition`): a condition object's `condition` key becomes `type`,
    a `conditions` list becomes one `condition` (an `all_of` when there is more
    than one), `functions` becomes `modifier` with each `function` renamed
    `type`, and the silk-touch `match_tool` predicate becomes the pin's
    `minecraft:tool/can_silk_touch`. One campaign rule on top: a leaf naming a
    mod item the package does not carry is pruned (an entry for an item the
    game does not have is dead data), and its alternatives keeps the remaining
    siblings so the guaranteed drop survives.
    """
    carried = set(BLOCKS) | set(ITEMS)
    source = load(archive, f"data/{NS}/loot_table/blocks/{name}.json")

    def condition(c):
        if not isinstance(c, dict):
            return c
        out = dict(c)
        kind = out.pop("condition", None)
        if kind is not None and "type" not in out:
            out["type"] = kind
        if out.get("type") == "minecraft:match_tool":
            predicate = json.dumps(out.get("predicate", {}))
            if "minecraft:silk_touch" in predicate:
                return "minecraft:tool/can_silk_touch"
        if "term" in out:
            out["term"] = condition(out["term"])
        if "terms" in out:
            out["terms"] = [condition(t) for t in out["terms"]]
        return out

    def conditions(cs):
        converted = [condition(c) for c in cs]
        if len(converted) == 1:
            return converted[0]
        return {"type": "minecraft:all_of", "terms": converted}

    def convert(entry: dict) -> dict | None:
        out = {}
        for key, value in entry.items():
            if key == "conditions":
                out["condition"] = conditions(value)
            elif key == "functions":
                modifiers = []
                for function in value:
                    function = dict(function)
                    if "function" in function and "type" not in function:
                        function["type"] = function.pop("function")
                    if "conditions" in function:
                        function["condition"] = conditions(function.pop("conditions"))
                    modifiers.append(function)
                out["modifier"] = modifiers
            elif key == "children":
                children = [convert(child) for child in value]
                out["children"] = [child for child in children if child is not None]
            else:
                out[key] = value
        item = out.get("name", "")
        if item.startswith(f"{NS}:") and item.split(":", 1)[1] not in carried:
            report.append(
                f"loot {name}: {item} is an item outside the slice -> entry pruned"
            )
            return None
        if "children" in out and not out["children"]:
            return None
        return out

    result = dict(source)
    result["pools"] = []
    for pool in source.get("pools", []):
        converted = {key: value for key, value in pool.items() if key != "entries"}
        if "conditions" in converted:
            converted["condition"] = conditions(converted.pop("conditions"))
        converted["entries"] = [
            entry
            for entry in (convert(raw) for raw in pool.get("entries", []))
            if entry is not None
        ]
        if converted["entries"]:
            result["pools"].append(converted)
    return result


def model_closure(archive: zipfile.ZipFile, block: str):
    """The models and textures a block's blockstate reaches."""
    models: dict[str, bytes] = {}
    textures: dict[str, bytes] = {}
    pending = []
    blockstate = load(archive, f"assets/{NS}/blockstates/{block}.json")
    pending.extend(referenced_models(blockstate))
    while pending:
        model = pending.pop()
        if model in models:
            continue
        path = f"assets/{NS}/models/{model.split(':', 1)[1]}.json"
        data = read(archive, path)
        models[model] = data
        body = json.loads(data)
        parent = body.get("parent", "")
        if parent.startswith(f"{NS}:"):
            pending.append(parent)
        for texture in body.get("textures", {}).values():
            if texture.startswith("#"):
                continue
            if texture.startswith(f"{NS}:"):
                name = texture.split(":", 1)[1]
                textures[name] = read(archive, f"assets/{NS}/textures/{name}.png")
    return models, textures


def referenced_models(value) -> list[str]:
    found = []
    if isinstance(value, dict):
        for key, child in value.items():
            if key == "model" and isinstance(child, str) and child.startswith(f"{NS}:"):
                found.append(child)
            else:
                found.extend(referenced_models(child))
    elif isinstance(value, list):
        for child in value:
            found.extend(referenced_models(child))
    return found


def build() -> tuple[dict[str, bytes], list[str]]:
    report: list[str] = []
    files: dict[str, bytes] = {}
    archive = jar()

    for block in BLOCKS:
        declaration = {"template": BLOCKS[block], "item": True}
        properties = dict(BLOCK_PROPERTIES.get(block, {}))
        if block in BLOCK_LIGHT:
            properties["light"] = BLOCK_LIGHT[block]
        if block in ICE_FAMILY:
            properties["sounds"] = ICE_SOUND
            properties["map_color"] = ICE_MAP_COLOR
        if properties:
            declaration["properties"] = properties
        files[f"data/{NS}/horizon/block/{block}.json"] = dump(declaration)
        files[f"data/{NS}/loot_table/blocks/{block}.json"] = dump(
            loot(block, archive, report)
        )
        files[f"assets/{NS}/blockstates/{block}.json"] = read(
            archive, f"assets/{NS}/blockstates/{block}.json"
        )
        models, textures = model_closure(archive, block)
        item = load(archive, f"assets/{NS}/models/item/{block}.json")
        target = item.get("parent")
        if target not in models:
            # The jar's item model parents a vanilla model (the bars' is
            # `minecraft:item/generated` over the block texture), not a block
            # model: carry it and point the definition at it, or the item would
            # show the blockstate's first model (a cross for the bars).
            files[f"assets/{NS}/models/item/{block}.json"] = read(
                archive, f"assets/{NS}/models/item/{block}.json"
            )
            target = f"{NS}:item/{block}"
        files[f"assets/{NS}/items/{block}.json"] = dump(
            {"model": {"type": "minecraft:model", "model": target}}
        )
        for model, data in models.items():
            files[f"assets/{NS}/models/{model.split(':', 1)[1]}.json"] = data
        for texture, data in textures.items():
            files[f"assets/{NS}/textures/{texture}.png"] = data
            # An animated texture keeps its frame metadata beside it.
            meta = f"assets/{NS}/textures/{texture}.png.mcmeta"
            if meta in archive.namelist():
                files[meta] = read(archive, meta)

    lang = load(archive, f"assets/{NS}/lang/en_us.json")
    names = {}
    for block in BLOCKS:
        key = f"block.{NS}.{block}"
        if key not in lang:
            raise SystemExit(f"jar lang has no {key}")
        names[key] = lang[key]
    for item in ITEMS:
        # Every carried item: a declaration (a plain vanilla item's
        # components), its item definition, its model and texture, and its name.
        files[f"data/{NS}/horizon/item/{item}.json"] = dump({"template": ITEMS[item]})
        files[f"assets/{NS}/models/item/{item}.json"] = read(
            archive, f"assets/{NS}/models/item/{item}.json"
        )
        files[f"assets/{NS}/items/{item}.json"] = dump(
            {"model": {"type": "minecraft:model", "model": f"{NS}:item/{item}"}}
        )
        files[f"assets/{NS}/textures/item/{item}.png"] = read(
            archive, f"assets/{NS}/textures/item/{item}.png"
        )
        key = f"item.{NS}.{item}"
        if key not in lang:
            raise SystemExit(f"jar lang has no {key}")
        names[key] = lang[key]
    for biome_name in BIOMES:
        key = f"biome.{NS}.{biome_name}"
        if key in lang:
            names[key] = lang[key]
    files[f"assets/{NS}/lang/en_us.json"] = dump(dict(sorted(names.items())))

    for name in BIOMES:
        files[f"data/{NS}/worldgen/biome/{name}.json"] = dump(biome(name, report))
    files[f"data/{NS}/worldgen/noise_settings/starlight.json"] = dump(
        noise_settings(report)
    )
    files[f"data/{NS}/worldgen/material_rule/starlight.json"] = dump(
        material_rule(report)
    )
    files[f"data/{NS}/worldgen/density_function/depth.json"] = dump(
        density_function(report)
    )
    files[f"data/{NS}/worldgen/noise/depth_offset.json"] = dump(noise(report))
    # The ore stage: every minecraft:ore configured feature and every placed
    # feature that runs one, plus the base-stone tag they match.
    for name in ORE_CONFIGURED:
        files[f"data/{NS}/worldgen/feature/{name}.json"] = dump(feature(name, report))
    for name in ORE_PLACED:
        files[f"data/{NS}/worldgen/placed_feature/{name}.json"] = dump(placed_feature(name))
    files[f"data/{NS}/tags/block/base_stone_starlight.json"] = dump(base_stone_tag(report))
    # The mod's blocks must join vanilla's motion-blocking heightmap tags: a
    # block outside them is air to OCEAN_FLOOR/MOTION_BLOCKING, so the ore
    # stage's floor precheck and freeze_top_layer saw an empty column
    # (measured at 7ec3f5b: OCEAN_FLOOR read 27 where the surface is 64).
    for tag in (
        "blocks_motion_in_heightmap",
        "blocks_motion_in_heightmap_no_leaves",
    ):
        files[f"data/minecraft/tags/block/{tag}.json"] = dump(
            {"values": [f"{NS}:{block}" for block in sorted(BLOCKS)]}
        )
    report.append(
        "heightmap tags: the mod's blocks join minecraft:blocks_motion_in_heightmap and _no_leaves (campaign fix, not the jar's)"
    )
    # The jar's mining-tag entries for the carried blocks (mineable/<tool>,
    # needs_*_tool): without them no tool is correct and the ores drop nothing.
    for path, tag in mining_tags(report).items():
        files[path] = dump(tag)
    # The jar's other vanilla block tags for the carried blocks (dirt, sand,
    # animals_spawnable_on, smelts_to_glass, mushroom_grow_block, the two
    # mangrove ones): sugar cane and cactus survival, huge mushrooms, animal
    # spawns and mangrove growth read them.
    for path, tag in vanilla_tags(report).items():
        files[path] = dump(tag)
    # The jar's cooking recipes whose input and output the package carries: the
    # ore blocks smelt and blast into their resource items, the cobbled stones
    # into their base stones. They stay in the passive `data/` tree (PASSIVE_PATHS
    # routes `data/<ns>/recipe/` there): both the world's recipe manager and the
    # startup station tables read the game's resource root.
    for path, recipe in cooking_recipes(archive, report).items():
        files[path] = recipe
    # The jar's crafting-table recipes the carried families complete (the
    # deepsilver compacting recipes and the vanilla-output shaped ones), and the
    # `c:ingots/deepsilver` item tag they key on. The recipes stay passive (the
    # station tables read them there); the tag rides the registered pack, which
    # the world's recipe manager reads.
    for path, recipe in crafting_recipes(archive, report).items():
        files[path] = recipe
    for path, tag in common_item_tags(report).items():
        files[path] = dump(tag)
    report.append(
        "ore stage: all 14 minecraft:ore configured features and their 20 placed features carried (the upper/lower variants included)"
    )
    return in_pack(files), report


#: World data that must stay in the package's own `data/` tree instead of the world pack:
#: the mining block tags and the other vanilla block tags the carried blocks join. The
#: level's tool rules and survival rules read the game's block tags
#: (`Items.block_tags`, the survival registry's tag table, both loaded from the game's
#: resource root), not a world's data packs, so a pack-carried copy never reaches them
#: (measured: the ores stayed at hand speed, 306 ticks, and dropped nothing with a
#: pack-carried tag).
#:
#: `dirt` is read by two tables: the level's survival rules (the resource root, above)
#: and the huge-mushroom feature's `can_place_on` predicate, which is a worldgen
#: predicate bound to the generator's tags from the world pack stack. The same bytes
#: are carried to both trees for it.
PASSIVE_PATHS = (
    "data/minecraft/tags/block/mineable/",
    "data/minecraft/tags/block/needs_",
    *(f"data/minecraft/tags/block/{tag}.json" for tag in VANILLA_TAGS),
    # The station recipe tables (the stonecutter's list) load at startup from
    # the game's resource root, like the tool tags above - a world pack never
    # reaches them (measured: a stonecutter with the pack-carried grate recipe
    # listed 0 recipes, while the crafting table crafted from the same pack).
    # The world's recipe manager reads the root too, so one passive copy is
    # enough for both.
    f"data/{NS}/recipe/",
)
DUAL_PATH_TAGS = ("dirt",)


def in_pack(files: dict[str, bytes]) -> dict[str, bytes]:
    """Route the world data into the registered pack; keep the registry declarations passive.

    Everything under `data/` except `data/<ns>/horizon/` is world data (worldgen registries and
    loot tables) and is invisible to the game in a native package's own tree; the `horizon/`
    files are the registry declarations the content loader reads there. `PASSIVE_PATHS` is the
    exception: the item tool rules and the station recipe tables read the game's own root, so
    the mining tags and the recipes stay passive.
    """
    pack: dict[str, bytes] = {}
    for path, data in files.items():
        passive = path.startswith(f"data/{NS}/horizon/") or path.startswith(PASSIVE_PATHS)
        if path.startswith("data/") and not passive:
            pack[f"{PACK_ROOT}/{path}"] = data
        else:
            pack[path] = data
    # `dirt` feeds two readers: the passive copy above is the level's survival
    # rules; the generator's huge-mushroom `can_place_on` reads the world pack's
    # tags, so the same bytes go there too.
    for tag in DUAL_PATH_TAGS:
        path = f"data/minecraft/tags/block/{tag}.json"
        if path in files:
            pack[f"{PACK_ROOT}/{path}"] = files[path]
    # The pack's declaration: format 121 is 26.3's `DATA_PACK_FORMAT`.
    pack[f"{PACK_ROOT}/pack.mcmeta"] = dump(
        {
            "pack": {
                "description": "Eternal Starlight: worldgen and loot",
                "pack_format": 121,
                "min_format": [121, 0],
                "max_format": [121, 0],
            }
        }
    )
    return pack


CARRY_DIRS = ("assets", "data")


def carried_on_disk() -> set[str]:
    found = set()
    for directory in CARRY_DIRS:
        for path in (ROOT / directory).rglob("*"):
            if path.is_file():
                found.add(path.relative_to(ROOT).as_posix())
    return found


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    files, report = build()
    expected = set(files)
    on_disk = carried_on_disk()
    if args.check:
        problems = []
        for path, data in files.items():
            target = ROOT / path
            if not target.exists():
                problems.append(f"missing {path}")
            elif target.read_bytes() != data:
                problems.append(f"differs {path}")
        for extra in sorted(on_disk - expected):
            problems.append(f"unexpected {extra}")
        for line in problems:
            print(line, file=sys.stderr)
        if problems:
            return 1
        total = sum(len(data) for data in files.values())
        print(f"OK {len(files)} files, {total} bytes")
        for line in report:
            print(f"  {line}")
        return 0
    if not args.write:
        print("pass --write or --check", file=sys.stderr)
        return 2
    for stale in sorted(on_disk - expected):
        (ROOT / stale).unlink()
    for path, data in files.items():
        target = ROOT / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    total = sum(len(data) for data in files.values())
    digest = hashlib.sha256()
    for path in sorted(files):
        digest.update(path.encode())
        digest.update(files[path])
    print(f"wrote {len(files)} files, {total} bytes, tree sha256 {digest.hexdigest()}")
    for line in report:
        print(f"  {line}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

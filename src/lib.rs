//! Eternal Starlight for Horizon: the Starlight dimension exists, is
//! enterable and generates for fifteen of its biomes.
//!
//! See `notes.md` for the scope, the jar inventory and the gaps. `runtime` holds
//! the port's pure logic and its tests, `table` the jar's parameter rows; this
//! file is the glue: the two registrations and the readout command.
//!
//! What the jar registers and what this port does with it:
//!
//! * `data/eternal_starlight/dimension/starlight.json` names the Java generator
//!   `eternal_starlight:biome_based`. Its class (`ESChunkGenerator`) extends
//!   vanilla's `NoiseBasedChunkGenerator` and only adds river fluid, so the
//!   dimension is registered over `minecraft:noise` with the mod's **own** noise
//!   settings (carried, converted to the 26.3 shape) and its own parameters.
//! * The biome source `eternal_starlight:multi_noise` is a Java type, so
//!   [`StarlightBiomes`] answers it in Rust over the carried parameter rows.
//! * The dimension type's fields are all expressible in `DimensionSettings`
//!   except the client effect id, which this slice records as a gap.
//!
//! The world data this port carries is a **registered server data pack**
//! (`assets/eternal_starlight/datapack/`, [`PACK_LOCATION`]): a native package's own `data/` is
//! passive content and the level's worldgen registry reads only packs, so without
//! [`Hooks::add_pack_finders`] the level does not open at all (see `notes.md`).

mod blazing;
mod ore_xp;
pub mod runtime;
mod starcore;
pub mod table;

use std::sync::OnceLock;

use mod_api::{
    self, AddPackFindersEvent, BiomeSource, BlockKey, ChunkAccess, ChunkGenerator,
    CommandArgumentValue, DimensionSettings, Flow, Hooks, HostSide, Identifier, PackPosition,
    PackRegistration, PackType, RegisterCommandsEvent, Registrar, RegistrationContext,
    RunModCommandEvent, ServerHost, Text, VanillaStages,
};

/// The pack's location inside this package: `assets/eternal_starlight/datapack/` holds a
/// `pack.mcmeta` and the `data/` tree of the world data (`tools/carry_content.py::PACK_ROOT`).
///
/// A native package's own `data/` is merged as passive content; the level's worldgen registry
/// reads only packs, and this port's generator asks for the feature stage, so the level refuses
/// to open without it:
/// `invalid generator resources: chunk generator eternal_starlight:biome_based runs vanilla
/// stages over the unknown noise settings eternal_starlight:starlight` (notes.md, "The
/// registered data pack").
const PACK_LOCATION: &str = "eternal_starlight:assets/eternal_starlight/datapack";

/// The dimension the jar ships, and the level `/execute in` names.
pub const DIMENSION: &str = "eternal_starlight:starlight";
/// The mod's biome source id, registered below and named by the dimension.
pub const BIOME_SOURCE: &str = "eternal_starlight:multi_noise";
/// The jar's chunk generator id.
pub const GENERATOR: &str = "eternal_starlight:biome_based";
/// The carried noise settings (`data/eternal_starlight/worldgen/noise_settings/`).
pub const NOISE_SETTINGS: &str = "eternal_starlight:starlight";
/// The biome a readout falls back to when the rule places nothing.
pub const DEFAULT_BLOCK: &str = "eternal_starlight:grimstone";

/// The mod's biome source: the slice's parameter rows, answered from the
/// precomputed lattice grid. Stateless after the first call, deterministic, and
/// independent of the seed (the climate it is given is the slice's
/// simplification; see `runtime::climate_at`).
struct StarlightBiomes;

impl BiomeSource for StarlightBiomes {
    fn possible_biomes(&self) -> Vec<String> {
        table::BIOMES.iter().map(|id| (*id).to_owned()).collect()
    }

    fn noise_biome(&self, quart: [i32; 3], _seed: i64) -> u16 {
        grid().biome_at(quart)
    }
}

/// The jar's `eternal_starlight:biome_based` generator, for slice 1.
///
/// The 0.9.1 class is Java and this campaign does not decompile: what the artefact
/// states is the biome table's per-biome `height`/`variance` (`biome_data`), the
/// noise settings' `default_block` (grimstone), `sea_level` (48) and the material
/// rule's layers. The generator builds each column from exactly those: the biome's
/// height plus its variance times a seeded value noise, grimstone below, water up
/// to sea level, and the rule's surface, bands and voidstone floor. `notes.md`
/// records this as the slice's stated reconstruction and what a later slice must
/// do to match the Java class exactly.
struct BiomeBased {
    bedrock: BlockKey,
    grimstone: BlockKey,
    nightfall_dirt: BlockKey,
    nightfall_grass: BlockKey,
    fantasy_grass: BlockKey,
    nightfall_mud: BlockKey,
    packed_nightfall_mud: BlockKey,
    voidstone: BlockKey,
    twilight_sand: BlockKey,
    dusted_gravel: BlockKey,
    eternal_ice: BlockKey,
    haze_ice: BlockKey,
    water: BlockKey,
}

impl BiomeBased {
    /// The state each layer is written with, in [`runtime::Layer`] order, plus
    /// water. Resolved once per chunk, as `ChunkAccess::state` requires.
    fn states(&self, chunk: &dyn ChunkAccess) -> [mod_api::BlockState; 13] {
        [
            chunk.state(self.bedrock),
            chunk.state(self.grimstone),
            chunk.state(self.nightfall_dirt),
            chunk.state(self.nightfall_grass),
            chunk.state(self.fantasy_grass),
            chunk.state(self.nightfall_mud),
            chunk.state(self.packed_nightfall_mud),
            chunk.state(self.voidstone),
            chunk.state(self.twilight_sand),
            chunk.state(self.dusted_gravel),
            chunk.state(self.eternal_ice),
            chunk.state(self.haze_ice),
            chunk.state(self.water),
        ]
    }
}

impl ChunkGenerator for BiomeBased {
    fn build_terrain(&self, chunk: &mut dyn ChunkAccess) {
        let states = self.states(chunk);
        let pos = chunk.pos();
        let seed = chunk.seed();
        let min_y = chunk.min_y();
        let ceiling = min_y + chunk.height();
        let sea = runtime::SEA_LEVEL;
        let min_x = pos.x * 16;
        let min_z = pos.z * 16;
        for x in 0..16 {
            for z in 0..16 {
                let world_x = min_x + x;
                let world_z = min_z + z;
                let biome =
                    grid().biome(&runtime::climate_at([world_x >> 2, sea >> 2, world_z >> 2]));
                let top = runtime::column_height(biome, world_x, world_z, seed).min(ceiling - 1);
                for y in min_y..ceiling {
                    let state = if y == min_y {
                        states[0]
                    } else if y <= top {
                        match runtime::column_layer(biome, y, top) {
                            Some(layer) => states[layer.index()],
                            None => states[1],
                        }
                    } else if top < sea && y < sea {
                        states[12]
                    } else {
                        continue;
                    };
                    chunk.set_block([world_x, y, world_z], state);
                }
            }
        }
    }

    /// The carried biomes' features are vanilla placed features, so the level
    /// asks for the feature stage; the surface, carvers and structures are this
    /// generator's own (the mod's carver and structures are Java types, recorded
    /// as gaps).
    fn vanilla_stages(&self) -> VanillaStages {
        VanillaStages {
            features: true,
            ..VanillaStages::default()
        }
    }
}

/// The lattice grid, built once for the process: 8,440 rows times 4,096 cells,
/// which is why `noise_biome` cannot scan the table per cell.
fn grid() -> &'static runtime::Grid {
    static GRID: OnceLock<runtime::Grid> = OnceLock::new();
    GRID.get_or_init(runtime::Grid::build)
}

/// The Starlight dimension type, from the jar's `dimension_type/starlight.json`,
/// with the generator Horizon's own noise generator runs.
fn settings() -> DimensionSettings {
    DimensionSettings {
        // "height": 384, "min_y": -64, "logical_height": 384
        min_y: -64,
        height: 384,
        logical_height: 384,
        // "has_skylight": true, "has_ceiling": false, "ambient_light": 0.0
        has_skylight: true,
        has_ceiling: false,
        ambient_light: 0.0,
        // The jar's own generator id, registered from [`BiomeBased`] below.
        generator: GENERATOR.to_owned(),
        noise_settings: NOISE_SETTINGS.to_owned(),
        biome: table::BIOMES[0].to_owned(),
        mod_biome_source: Some(BIOME_SOURCE.to_owned()),
        // "fixed_time": 12900 — the sky does not advance. `DimensionSettings`
        // has no fixed time value; notes.md records the difference.
        has_fixed_time: true,
        // "coordinate_scale": 1.0, "infiniburn": "#minecraft:infiniburn_overworld"
        coordinate_scale: 1.0,
        // "monster_spawn_light_level": uniform 0..=7,
        // "monster_spawn_block_light_limit": 7
        monster_spawn_light_level: (0, 7),
        monster_spawn_block_light_limit: 7,
        // "respawn_anchor_works": true, "has_raids": false, "piglin_safe": false,
        // "ultrawarm": false, "natural": true, "bed_works": true
        respawn_anchor_works: true,
        can_start_raid: false,
        nether_portal_spawns_piglin: false,
        piglins_zombify: false,
        water_evaporates: false,
        fast_lava: false,
        // The noise settings' own sea level.
        sea_level: Some(48),
        // "effects": "eternal_starlight:special_effect" is client-only and out
        // of this slice; the sky stays the Overworld's.
        skybox: "overworld".to_owned(),
        bed_can_sleep: "when_dark".to_owned(),
        bed_can_set_spawn: "always".to_owned(),
        day_cycle: "overworld".to_owned(),
        ..DimensionSettings::default()
    }
}

/// The mod has no state of its own: the grid is a process-wide `OnceLock`.
#[derive(Default)]
struct Mod;

#[mod_api::horizon_mod]
impl Hooks for Mod {
    /// Once, at startup: the biome source and the dimension, in that order, so
    /// the dimension can name the source.
    fn register(&self, r: &mut dyn Registrar, _cx: &RegistrationContext) {
        r.register_biome_source(BIOME_SOURCE, StarlightBiomes);
        // The ores' experience: one part on every carried ore, answering the
        // jar's range (no experience declaration field exists at this pin).
        ore_xp::declare(r);
        // The starcore block's lava absorb: one part on it (a neighbour update
        // schedules the search; the tick drains the lava and swaps the block).
        starcore::declare(r);
        // The blazing block's water revert and pickaxe -> starcore_light.
        blazing::declare(r);
        let blocks = BiomeBased {
            bedrock: r.block_key("minecraft:bedrock"),
            grimstone: r.block_key("eternal_starlight:grimstone"),
            nightfall_dirt: r.block_key("eternal_starlight:nightfall_dirt"),
            nightfall_grass: r.block_key("eternal_starlight:nightfall_grass_block"),
            fantasy_grass: r.block_key("eternal_starlight:fantasy_grass_block"),
            nightfall_mud: r.block_key("eternal_starlight:nightfall_mud"),
            packed_nightfall_mud: r.block_key("eternal_starlight:packed_nightfall_mud"),
            voidstone: r.block_key("eternal_starlight:voidstone"),
            twilight_sand: r.block_key("eternal_starlight:twilight_sand"),
            dusted_gravel: r.block_key("eternal_starlight:dusted_gravel"),
            eternal_ice: r.block_key("eternal_starlight:eternal_ice"),
            haze_ice: r.block_key("eternal_starlight:haze_ice"),
            water: r.block_key("minecraft:water"),
        };
        r.register_chunk_generator(GENERATOR, blocks);
        r.register_dimension("starlight", settings());
    }

    /// Offer the carried world data as a server data pack.
    ///
    /// The package's own `data/` tree holds only the `horizon/` registry declarations; the
    /// noise settings, the material rule, the density function, the noise and the biomes
    /// live in `assets/eternal_starlight/datapack/`, a real pack (`pack.mcmeta` + `data/`),
    /// registered always-active and hidden so it loads in every world without a screen entry.
    fn add_pack_finders(&self, _host: HostSide, event: &mut AddPackFindersEvent<'_>) {
        if event.packs.pack_type() != PackType::ServerData {
            return;
        }
        // The id is a constant of this crate; a refusal would be a build-time mistake, and the
        // engine reports it (`PackFinderError`) rather than the mod acting on it.
        let Ok(location) = Identifier::parse(PACK_LOCATION) else {
            return;
        };
        let mut pack = PackRegistration::new(
            location,
            PackType::ServerData,
            Text::literal("Eternal Starlight data"),
        );
        pack.always_active = true;
        pack.hidden = true;
        pack.position = PackPosition::Bottom;
        let _ = event.packs.add_pack_finders(pack);
    }

    /// `/eternal_starlight status [<x> <y> <z>]`: the registered dimension, the
    /// biome count and this cell's answer.
    ///
    /// This pin's usage parser reads one word per argument, so an optional group is declared as
    /// two commands (the bare form and the three-argument form); a `[<x> <y> <z>]` group is
    /// refused at startup with `` `[<x:integer>` is not `<name:kind>` ``.
    fn register_commands(&self, _host: &mut dyn ServerHost, event: &mut RegisterCommandsEvent<'_>) {
        event
            .commands
            .push(mod_api::Command::new("eternal_starlight status"));
        event.commands.push(mod_api::Command::new(
            "eternal_starlight status <x:integer> <y:integer> <z:integer>",
        ));
    }

    /// Answer `status`, and let every other usage through.
    fn run_mod_command(
        &self,
        host: &mut dyn ServerHost,
        event: &mut RunModCommandEvent<'_>,
    ) -> Flow {
        const NAME: &str = "eternal_starlight";
        if event.command.literals.first().map(String::as_str) != Some(NAME) {
            return Flow::Continue;
        }
        if event.command.literals.get(1).map(String::as_str) != Some("status") {
            return Flow::Continue;
        }
        let block = match (
            integer(event.command, "x"),
            integer(event.command, "y"),
            integer(event.command, "z"),
        ) {
            (Some(x), Some(y), Some(z)) => [x, y, z],
            // No position: the invocation's own, as `/execute positioned` set it.
            _ => event.command.position.map(|value| value.floor() as i32),
        };
        let quart = [block[0] >> 2, block[1] >> 2, block[2] >> 2];
        let climate = runtime::climate_at(quart);
        let biome = grid().biome(&climate);
        let index = usize::from(biome);
        let surface =
            runtime::surface_layer(biome, 0, false).map_or(DEFAULT_BLOCK, runtime::Layer::id);
        let line = runtime::status_line(
            DIMENSION,
            block,
            table::BIOMES[index],
            table::BIOMES.len(),
            surface,
        );
        let _ = host.commands().feedback(Text::literal(line));
        Flow::Cancel
    }
}

/// The `integer` argument `name`, if the command carried it.
fn integer(command: &mod_api::CommandInvocation, name: &str) -> Option<i32> {
    match command.argument(name) {
        Some(CommandArgumentValue::Integer(value)) => Some(*value),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    //! The carried world data is a registered server data pack, not the package's passive
    //! `data/` tree (notes.md, "The registered data pack") - except the block tags and the
    //! recipes, which the game's startup tables read from its own resource root.

    use std::path::{Path, PathBuf};

    use super::PACK_LOCATION;

    /// The package root: the directory `cargo test` runs this crate from.
    fn package() -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR"))
    }

    fn pack_root() -> PathBuf {
        package().join("assets/eternal_starlight/datapack")
    }

    /// Every file under `root`, as paths relative to it.
    fn files(root: &Path) -> Vec<PathBuf> {
        let mut found = Vec::new();
        let mut pending = vec![root.to_path_buf()];
        while let Some(directory) = pending.pop() {
            let Ok(entries) = std::fs::read_dir(&directory) else {
                continue;
            };
            for entry in entries.flatten() {
                let path = entry.path();
                if path.is_dir() {
                    pending.push(path);
                } else {
                    found.push(path.strip_prefix(root).unwrap_or(&path).to_path_buf());
                }
            }
        }
        found
    }

    #[test]
    fn the_finder_registers_the_pack_the_carry_writes() {
        assert_eq!(
            PACK_LOCATION, "eternal_starlight:assets/eternal_starlight/datapack",
            "the finder would register a directory the carry does not write"
        );
        let meta = std::fs::read_to_string(pack_root().join("pack.mcmeta"))
            .expect("the pack root has no pack.mcmeta: the finder would refuse the pack");
        assert!(
            meta.contains("\"pack_format\": 121"),
            "pack.mcmeta is not 26.3's data pack format: {meta}"
        );
    }

    #[test]
    fn the_pack_holds_the_registry_files_the_dimension_names() {
        let data = pack_root().join("data/eternal_starlight");
        for path in [
            "worldgen/noise_settings/starlight.json",
            "worldgen/material_rule/starlight.json",
            "worldgen/density_function/depth.json",
            "worldgen/noise/depth_offset.json",
            "worldgen/biome/starlight_forest.json",
            "worldgen/biome/starlight_dense_forest.json",
            "worldgen/biome/glimmer_scrubland.json",
            "worldgen/biome/dark_swamp.json",
            "worldgen/biome/icy_sea.json",
            "worldgen/biome/grim_shore.json",
            "worldgen/biome/starlight_taiga.json",
            "worldgen/biome/scarlet_forest.json",
            "worldgen/biome/umbral_plains.json",
            "worldgen/biome/starlit_sky.json",
            "worldgen/biome/warm_shore.json",
            "worldgen/biome/starlit_sea.json",
            "worldgen/biome/spiral_kelp_forest.json",
            "worldgen/biome/lucent_mycelium_isle.json",
            "worldgen/biome/starlight_permafrost_forest.json",
        ] {
            assert!(
                data.join(path).is_file(),
                "the pack is missing {path}: the worldgen registry would not see it"
            );
        }
    }

    /// The ore stage's carried configured features and the mod ore states each
    /// one writes (empty: it writes only vanilla or already-carried blocks).
    const ORE_STAGE: [(&str, &[&str]); 14] = [
        (
            "deepsilver_ore",
            &[
                "grimstone_deepsilver_ore",
                "voidstone_deepsilver_ore",
                "eternal_ice_deepsilver_ore",
                "haze_ice_deepsilver_ore",
                "nightfall_mud_deepsilver_ore",
                "packed_nightfall_mud_deepsilver_ore",
            ],
        ),
        // Writes minecraft:deepslate over the base-stone tag.
        ("deepslate_ore", &[]),
        ("dimslag_ore", &["dimslag"]),
        ("glowing_grimstone_ore", &["glowing_grimstone"]),
        ("glowing_nightfall_mud_ore", &["glowing_nightfall_mud"]),
        ("glowing_voidstone_ore", &["glowing_voidstone"]),
        (
            "malarite_ore",
            &[
                "grimstone_malarite_ore",
                "voidstone_malarite_ore",
                "nightfall_mud_malarite_ore",
                "packed_nightfall_mud_malarite_ore",
            ],
        ),
        // Writes eternal_starlight:nightfall_dirt, already carried.
        ("nightfall_dirt_ore", &[]),
        (
            "redstone_ore",
            &[
                "grimstone_redstone_ore",
                "voidstone_redstone_ore",
                "eternal_ice_redstone_ore",
                "haze_ice_redstone_ore",
            ],
        ),
        (
            "saltpeter_ore",
            &[
                "grimstone_saltpeter_ore",
                "voidstone_saltpeter_ore",
                "eternal_ice_saltpeter_ore",
                "haze_ice_saltpeter_ore",
            ],
        ),
        // Writes the already-carried twilight sand over dusted gravel.
        ("sand_ore", &["twilight_sand"]),
        (
            "starcore_ore",
            &[
                "grimstone_starcore_ore",
                "voidstone_starcore_ore",
                "eternal_ice_starcore_ore",
                "haze_ice_starcore_ore",
            ],
        ),
        (
            "starlit_diamond_ore",
            &[
                "grimstone_starlit_diamond_ore",
                "voidstone_starlit_diamond_ore",
                "eternal_ice_starlit_diamond_ore",
                "haze_ice_starlit_diamond_ore",
            ],
        ),
        // Writes minecraft:stone over the base-stone tag.
        ("stone_ore", &[]),
    ];

    /// Every carried placed feature of the ore stage and the configured feature
    /// it runs: the single ones, and the upper/lower variants of the deep ores.
    const ORE_PLACED: [(&str, &str); 20] = [
        ("deepslate_ore", "deepslate_ore"),
        ("dimslag_ore", "dimslag_ore"),
        ("glowing_grimstone_ore", "glowing_grimstone_ore"),
        ("glowing_nightfall_mud_ore", "glowing_nightfall_mud_ore"),
        ("glowing_voidstone_ore", "glowing_voidstone_ore"),
        ("lower_deepsilver_ore", "deepsilver_ore"),
        ("lower_malarite_ore", "malarite_ore"),
        ("lower_redstone_ore", "redstone_ore"),
        ("lower_saltpeter_ore", "saltpeter_ore"),
        ("lower_starcore_ore", "starcore_ore"),
        ("lower_starlit_diamond_ore", "starlit_diamond_ore"),
        ("nightfall_dirt_ore", "nightfall_dirt_ore"),
        ("sand_ore", "sand_ore"),
        ("stone_ore", "stone_ore"),
        ("upper_deepsilver_ore", "deepsilver_ore"),
        ("upper_malarite_ore", "malarite_ore"),
        ("upper_redstone_ore", "redstone_ore"),
        ("upper_saltpeter_ore", "saltpeter_ore"),
        ("upper_starcore_ore", "starcore_ore"),
        ("upper_starlit_diamond_ore", "starlit_diamond_ore"),
    ];

    #[test]
    fn the_ore_stage_is_carried_with_its_blocks() {
        let data = pack_root().join("data/eternal_starlight");
        for (feature, blocks) in ORE_STAGE {
            // 26.3's configured-feature registry is `worldgen/feature/` (the
            // upgrade renames `configured_feature`), and its ore config is
            // flattened: `size` and `targets` sit beside `type`, not under `config`.
            let configured = data.join(format!("worldgen/feature/{feature}.json"));
            let text = std::fs::read_to_string(&configured)
                .unwrap_or_else(|_| panic!("the pack is missing {feature} (configured)"));
            assert!(
                text.contains("\"minecraft:ore\""),
                "{feature} is not an ore feature: {text}"
            );
            for block in blocks {
                assert!(
                    text.contains(&format!("\"eternal_starlight:{block}\"")),
                    "{feature} does not write {block}: {text}"
                );
            }
            assert!(
                text.contains("\"size\"") && !text.contains("\"config\""),
                "{feature} is not in 26.3's flattened shape: {text}"
            );
        }
        for (placed, feature) in ORE_PLACED {
            let path = data.join(format!("worldgen/placed_feature/{placed}.json"));
            let text = std::fs::read_to_string(&path)
                .unwrap_or_else(|_| panic!("the pack is missing {placed} (placed)"));
            assert!(
                text.contains(&format!("\"eternal_starlight:{feature}\"")),
                "{placed}'s placed feature does not name {feature}: {text}"
            );
            for modifier in [
                "minecraft:count",
                "minecraft:in_square",
                "minecraft:height_range",
                "minecraft:biome",
            ] {
                assert!(
                    text.contains(modifier),
                    "{placed}'s placement lost {modifier}: {text}"
                );
            }
        }
        // The ore blocks: declaration (with the mod class's light level),
        // assets, item definition, loot and texture.
        for (block, light) in [
            ("dimslag", 0),
            ("glowing_grimstone", 10),
            ("glowing_nightfall_mud", 15),
            ("glowing_voidstone", 10),
            ("grimstone_starcore_ore", 8),
            ("voidstone_starcore_ore", 4),
            ("eternal_ice_starcore_ore", 3),
            ("haze_ice_starcore_ore", 2),
            ("grimstone_redstone_ore", 0),
            ("voidstone_redstone_ore", 0),
            ("eternal_ice_redstone_ore", 0),
            ("haze_ice_redstone_ore", 0),
            ("grimstone_deepsilver_ore", 0),
            ("voidstone_deepsilver_ore", 0),
            ("eternal_ice_deepsilver_ore", 0),
            ("haze_ice_deepsilver_ore", 0),
            ("nightfall_mud_deepsilver_ore", 0),
            ("packed_nightfall_mud_deepsilver_ore", 0),
            ("grimstone_malarite_ore", 0),
            ("voidstone_malarite_ore", 0),
            ("nightfall_mud_malarite_ore", 0),
            ("packed_nightfall_mud_malarite_ore", 0),
            ("grimstone_saltpeter_ore", 0),
            ("voidstone_saltpeter_ore", 0),
            ("eternal_ice_saltpeter_ore", 0),
            ("haze_ice_saltpeter_ore", 0),
            ("grimstone_starlit_diamond_ore", 0),
            ("voidstone_starlit_diamond_ore", 0),
            ("eternal_ice_starlit_diamond_ore", 0),
            ("haze_ice_starlit_diamond_ore", 0),
        ] {
            for path in [
                format!("data/eternal_starlight/horizon/block/{block}.json"),
                format!("assets/eternal_starlight/blockstates/{block}.json"),
                format!("assets/eternal_starlight/models/block/{block}.json"),
                format!("assets/eternal_starlight/items/{block}.json"),
                format!("assets/eternal_starlight/textures/block/{block}.png"),
                format!(
                    "assets/eternal_starlight/datapack/data/eternal_starlight/loot_table/blocks/{block}.json"
                ),
            ] {
                assert!(
                    package().join(&path).is_file(),
                    "the ore block {block} is missing {path}"
                );
            }
            if light > 0 {
                let path = format!("data/eternal_starlight/horizon/block/{block}.json");
                let declaration = std::fs::read_to_string(package().join(path))
                    .expect("the declaration was checked above");
                assert!(
                    declaration.contains(&format!("\"light\": {light}")),
                    "{block} lost its light level {light}: {declaration}"
                );
            }
        }
        assert!(
            data.join("tags/block/base_stone_starlight.json").is_file(),
            "the base stone tag dimslag's feature matches is not carried"
        );
        let tag = std::fs::read_to_string(data.join("tags/block/base_stone_starlight.json"))
            .expect("the tag was checked above");
        assert!(
            tag.contains("eternal_starlight:grimstone"),
            "the base stone tag lost grimstone: {tag}"
        );
        assert!(
            !tag.contains("radianite"),
            "the tag names radianite, which the package does not carry: a missing required entry \
             drops the whole tag and dimslag's target would match nothing: {tag}"
        );
        let carried: Vec<String> = ORE_PLACED
            .iter()
            .map(|(placed, _)| format!("eternal_starlight:{placed}"))
            .collect();
        fn id_char(c: char) -> bool {
            c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_' || c == ':'
        }
        let mut used = std::collections::BTreeSet::new();
        for biome in crate::table::BIOMES {
            let name = biome
                .strip_prefix("eternal_starlight:")
                .expect("a mod biome");
            let path = data.join(format!("worldgen/biome/{name}.json"));
            let text =
                std::fs::read_to_string(path).unwrap_or_else(|_| panic!("{name} is not carried"));
            let mut rest = text.as_str();
            while let Some(at) = rest.find("eternal_starlight:") {
                let tail = &rest[at..];
                let end = tail.find(|c: char| !id_char(c)).unwrap_or(tail.len());
                let id = tail[..end].to_owned();
                assert!(
                    carried.contains(&id),
                    "the carried biome {name} names {id}, which the pack does not carry"
                );
                used.insert(id);
                rest = &tail[end..];
            }
            // starlit_sky is the one carried biome whose jar file has no feature
            // steps at all (measured: 0 steps), so the ore stage cannot reach it.
            if name != "starlit_sky" {
                assert!(
                    text.contains("\"eternal_starlight:glowing_grimstone_ore\""),
                    "the ore stage never reaches {name}"
                );
            }
        }
        assert_eq!(
            used.len(),
            ORE_PLACED.len(),
            "a carried ore feature is named by no biome: {used:?}"
        );
        for (biome, feature) in [
            ("dark_swamp", "eternal_starlight:glowing_nightfall_mud_ore"),
            ("dark_swamp", "eternal_starlight:upper_malarite_ore"),
            ("dark_swamp", "eternal_starlight:lower_malarite_ore"),
            ("starlit_sea", "eternal_starlight:sand_ore"),
            ("grim_shore", "eternal_starlight:dimslag_ore"),
            (
                "starlight_permafrost_forest",
                "eternal_starlight:upper_starlit_diamond_ore",
            ),
            (
                "starlight_permafrost_forest",
                "eternal_starlight:lower_starlit_diamond_ore",
            ),
        ] {
            let path = data.join(format!("worldgen/biome/{biome}.json"));
            let text = std::fs::read_to_string(path).expect("the biome is carried");
            assert!(text.contains(feature), "{biome} does not name {feature}");
        }
    }

    /// The five items the ore-stage loot tables drop: declared, modelled,
    /// textured and named, and every ore block's carried loot keeps the jar's
    /// resource drop and its functions. A loot entry for an item the game does
    /// not have is dead data, so the block used to drop itself instead.
    #[test]
    fn the_ore_loot_drops_its_resource_items() {
        let package = package();
        let lang =
            std::fs::read_to_string(package.join("assets/eternal_starlight/lang/en_us.json"))
                .expect("the carried lang file is read");
        for id in [
            "raw_deepsilver",
            "malarite",
            "saltpeter_powder",
            "starcore",
            "starlit_diamond",
        ] {
            let declaration =
                std::fs::read_to_string(package.join(format!(
                    "data/eternal_starlight/horizon/item/{id}.json"
                )))
                .unwrap_or_else(|_| {
                    panic!("the item {id} is not declared: its ore would drop an item the game does not have")
                });
            assert!(
                declaration.contains("\"template\""),
                "{id} is not a template item: {declaration}"
            );
            for path in [
                format!("assets/eternal_starlight/items/{id}.json"),
                format!("assets/eternal_starlight/models/item/{id}.json"),
                format!("assets/eternal_starlight/textures/item/{id}.png"),
            ] {
                assert!(package.join(&path).is_file(), "{id} is missing {path}");
            }
            assert!(
                lang.contains(&format!("\"item.eternal_starlight.{id}\"")),
                "{id} has no carried name: {lang}"
            );
        }
        // Every ore block's loot: the silk-touch alternative names the block,
        // and the plain drop is the jar's resource child with its functions
        // (set_count where the jar counts, apply_bonus ore_drops, explosion_decay).
        for (block, item, counted) in [
            (
                "grimstone_deepsilver_ore",
                "eternal_starlight:raw_deepsilver",
                false,
            ),
            (
                "voidstone_deepsilver_ore",
                "eternal_starlight:raw_deepsilver",
                false,
            ),
            (
                "nightfall_mud_deepsilver_ore",
                "eternal_starlight:raw_deepsilver",
                false,
            ),
            ("grimstone_malarite_ore", "eternal_starlight:malarite", true),
            (
                "packed_nightfall_mud_malarite_ore",
                "eternal_starlight:malarite",
                true,
            ),
            (
                "haze_ice_saltpeter_ore",
                "eternal_starlight:saltpeter_powder",
                true,
            ),
            ("voidstone_starcore_ore", "eternal_starlight:starcore", true),
            (
                "eternal_ice_starlit_diamond_ore",
                "eternal_starlight:starlit_diamond",
                false,
            ),
            ("grimstone_redstone_ore", "minecraft:redstone", true),
        ] {
            let text = std::fs::read_to_string(package.join(format!(
                "assets/eternal_starlight/datapack/data/eternal_starlight/loot_table/blocks/{block}.json"
            )))
            .unwrap_or_else(|_| panic!("{block} has no carried loot table"));
            assert!(
                text.contains("\"minecraft:alternatives\""),
                "{block} has no alternatives: the silk-touch drop is not distinguished: {text}"
            );
            assert!(
                text.contains("\"minecraft:tool/can_silk_touch\""),
                "{block} does not gate its block drop on silk touch: {text}"
            );
            assert_eq!(
                text.matches(&format!("\"name\": \"eternal_starlight:{block}\""))
                    .count(),
                1,
                "{block} must name itself once (the silk-touch child): {text}"
            );
            assert!(
                text.contains(&format!("\"name\": \"{item}\"")),
                "{block} does not drop {item}: {text}"
            );
            for function in [
                "minecraft:apply_bonus",
                "minecraft:ore_drops",
                "minecraft:explosion_decay",
            ] {
                assert!(
                    text.contains(function),
                    "{block} lost the jar's {function}: {text}"
                );
            }
            assert_eq!(
                text.contains("minecraft:set_count"),
                counted,
                "{block}: set_count presence must match the jar's count range"
            );
        }
    }

    /// The secondary drops an earlier ore-stage slice pruned: `dimslag` rolls
    /// `table_bonus` for its nugget alternatives (`random_chance` picks the
    /// oxidized golem steel one) and `dusted_gravel` rolls `table_bonus` for
    /// `dusted_shard`. Their items are carried now, so the leaves stay in the
    /// jar's tables instead of being pruned to the guaranteed block drop.
    #[test]
    fn the_bonus_loot_drops_its_items() {
        let package = package();
        let lang =
            std::fs::read_to_string(package.join("assets/eternal_starlight/lang/en_us.json"))
                .expect("the carried lang file is read");
        for id in [
            "deepsilver_nugget",
            "oxidized_golem_steel_nugget",
            "dusted_shard",
        ] {
            let declaration = std::fs::read_to_string(package.join(format!(
                "data/eternal_starlight/horizon/item/{id}.json"
            )))
            .unwrap_or_else(|_| {
                panic!(
                    "the item {id} is not declared: its loot entry would drop an item the game does not have"
                )
            });
            assert!(
                declaration.contains("\"template\""),
                "{id} is not a template item: {declaration}"
            );
            for path in [
                format!("assets/eternal_starlight/items/{id}.json"),
                format!("assets/eternal_starlight/models/item/{id}.json"),
                format!("assets/eternal_starlight/textures/item/{id}.png"),
            ] {
                assert!(package.join(&path).is_file(), "{id} is missing {path}");
            }
            assert!(
                lang.contains(&format!("\"item.eternal_starlight.{id}\"")),
                "{id} has no carried name: {lang}"
            );
        }
        let loot = |block: &str| {
            std::fs::read_to_string(package.join(format!(
                "assets/eternal_starlight/datapack/data/eternal_starlight/loot_table/blocks/{block}.json"
            )))
            .unwrap_or_else(|_| panic!("{block} has no carried loot table"))
        };
        // dimslag: table_bonus(fortune) -> [random_chance 5% oxidized nugget,
        // deepsilver nugget], then the block itself. The chances are the jar's.
        let dimslag = loot("dimslag");
        for marker in [
            "\"minecraft:table_bonus\"",
            "\"minecraft:random_chance\"",
            "\"name\": \"eternal_starlight:deepsilver_nugget\"",
            "\"name\": \"eternal_starlight:oxidized_golem_steel_nugget\"",
            "0.15",
            "0.25",
            "0.5",
            "1.0",
            "0.05",
        ] {
            assert!(
                dimslag.contains(marker),
                "dimslag loot lost {marker}: {dimslag}"
            );
        }
        // dusted_gravel: table_bonus(fortune) -> dusted_shard, then the block.
        let gravel = loot("dusted_gravel");
        for marker in [
            "\"minecraft:table_bonus\"",
            "\"name\": \"eternal_starlight:dusted_shard\"",
            "0.14285715",
        ] {
            assert!(
                gravel.contains(marker),
                "dusted_gravel loot lost {marker}: {gravel}"
            );
        }
    }

    /// The jar's cooking recipes whose input and output the package carries:
    /// every ore block smelts (furnace) and blasts (blast furnace) into its
    /// resource, the cobbled stones into their base stones. A recipe naming an
    /// id the package does not have is dead data (it loads and never crafts),
    /// so the table is exactly the carried set, and the carry writes it with the
    /// ingredient in 26.3's shape (a bare id, not 1.21.1's `{"item": …}`).
    const COOKING_RECIPES: [(&str, &str, &str, u32, &str); 56] = [
        (
            "deepsilver_ingot_blasting_from_eternal_ice_deepsilver_ore",
            "eternal_starlight:eternal_ice_deepsilver_ore",
            "eternal_starlight:deepsilver_ingot",
            1,
            "blasting",
        ),
        (
            "deepsilver_ingot_blasting_from_grimstone_deepsilver_ore",
            "eternal_starlight:grimstone_deepsilver_ore",
            "eternal_starlight:deepsilver_ingot",
            1,
            "blasting",
        ),
        (
            "deepsilver_ingot_blasting_from_haze_ice_deepsilver_ore",
            "eternal_starlight:haze_ice_deepsilver_ore",
            "eternal_starlight:deepsilver_ingot",
            1,
            "blasting",
        ),
        (
            "deepsilver_ingot_blasting_from_nightfall_mud_deepsilver_ore",
            "eternal_starlight:nightfall_mud_deepsilver_ore",
            "eternal_starlight:deepsilver_ingot",
            1,
            "blasting",
        ),
        (
            "deepsilver_ingot_blasting_from_packed_nightfall_mud_deepsilver_ore",
            "eternal_starlight:packed_nightfall_mud_deepsilver_ore",
            "eternal_starlight:deepsilver_ingot",
            1,
            "blasting",
        ),
        (
            "deepsilver_ingot_blasting_from_raw_deepsilver",
            "eternal_starlight:raw_deepsilver",
            "eternal_starlight:deepsilver_ingot",
            1,
            "blasting",
        ),
        (
            "deepsilver_ingot_blasting_from_voidstone_deepsilver_ore",
            "eternal_starlight:voidstone_deepsilver_ore",
            "eternal_starlight:deepsilver_ingot",
            1,
            "blasting",
        ),
        (
            "deepsilver_ingot_smelting_from_eternal_ice_deepsilver_ore",
            "eternal_starlight:eternal_ice_deepsilver_ore",
            "eternal_starlight:deepsilver_ingot",
            1,
            "smelting",
        ),
        (
            "deepsilver_ingot_smelting_from_grimstone_deepsilver_ore",
            "eternal_starlight:grimstone_deepsilver_ore",
            "eternal_starlight:deepsilver_ingot",
            1,
            "smelting",
        ),
        (
            "deepsilver_ingot_smelting_from_haze_ice_deepsilver_ore",
            "eternal_starlight:haze_ice_deepsilver_ore",
            "eternal_starlight:deepsilver_ingot",
            1,
            "smelting",
        ),
        (
            "deepsilver_ingot_smelting_from_nightfall_mud_deepsilver_ore",
            "eternal_starlight:nightfall_mud_deepsilver_ore",
            "eternal_starlight:deepsilver_ingot",
            1,
            "smelting",
        ),
        (
            "deepsilver_ingot_smelting_from_packed_nightfall_mud_deepsilver_ore",
            "eternal_starlight:packed_nightfall_mud_deepsilver_ore",
            "eternal_starlight:deepsilver_ingot",
            1,
            "smelting",
        ),
        (
            "deepsilver_ingot_smelting_from_raw_deepsilver",
            "eternal_starlight:raw_deepsilver",
            "eternal_starlight:deepsilver_ingot",
            1,
            "smelting",
        ),
        (
            "deepsilver_ingot_smelting_from_voidstone_deepsilver_ore",
            "eternal_starlight:voidstone_deepsilver_ore",
            "eternal_starlight:deepsilver_ingot",
            1,
            "smelting",
        ),
        (
            "grimstone_smelting_from_cobbled_grimstone",
            "eternal_starlight:cobbled_grimstone",
            "eternal_starlight:grimstone",
            1,
            "smelting",
        ),
        (
            "malarite_blasting_from_grimstone_malarite_ore",
            "eternal_starlight:grimstone_malarite_ore",
            "eternal_starlight:malarite",
            1,
            "blasting",
        ),
        (
            "malarite_blasting_from_nightfall_mud_malarite_ore",
            "eternal_starlight:nightfall_mud_malarite_ore",
            "eternal_starlight:malarite",
            1,
            "blasting",
        ),
        (
            "malarite_blasting_from_packed_nightfall_mud_malarite_ore",
            "eternal_starlight:packed_nightfall_mud_malarite_ore",
            "eternal_starlight:malarite",
            1,
            "blasting",
        ),
        (
            "malarite_blasting_from_voidstone_malarite_ore",
            "eternal_starlight:voidstone_malarite_ore",
            "eternal_starlight:malarite",
            1,
            "blasting",
        ),
        (
            "malarite_smelting_from_grimstone_malarite_ore",
            "eternal_starlight:grimstone_malarite_ore",
            "eternal_starlight:malarite",
            1,
            "smelting",
        ),
        (
            "malarite_smelting_from_nightfall_mud_malarite_ore",
            "eternal_starlight:nightfall_mud_malarite_ore",
            "eternal_starlight:malarite",
            1,
            "smelting",
        ),
        (
            "malarite_smelting_from_packed_nightfall_mud_malarite_ore",
            "eternal_starlight:packed_nightfall_mud_malarite_ore",
            "eternal_starlight:malarite",
            1,
            "smelting",
        ),
        (
            "malarite_smelting_from_voidstone_malarite_ore",
            "eternal_starlight:voidstone_malarite_ore",
            "eternal_starlight:malarite",
            1,
            "smelting",
        ),
        (
            "redstone_blasting_from_eternal_ice_redstone_ore",
            "eternal_starlight:eternal_ice_redstone_ore",
            "minecraft:redstone",
            1,
            "blasting",
        ),
        (
            "redstone_blasting_from_grimstone_redstone_ore",
            "eternal_starlight:grimstone_redstone_ore",
            "minecraft:redstone",
            1,
            "blasting",
        ),
        (
            "redstone_blasting_from_haze_ice_redstone_ore",
            "eternal_starlight:haze_ice_redstone_ore",
            "minecraft:redstone",
            1,
            "blasting",
        ),
        (
            "redstone_blasting_from_voidstone_redstone_ore",
            "eternal_starlight:voidstone_redstone_ore",
            "minecraft:redstone",
            1,
            "blasting",
        ),
        (
            "redstone_smelting_from_eternal_ice_redstone_ore",
            "eternal_starlight:eternal_ice_redstone_ore",
            "minecraft:redstone",
            1,
            "smelting",
        ),
        (
            "redstone_smelting_from_grimstone_redstone_ore",
            "eternal_starlight:grimstone_redstone_ore",
            "minecraft:redstone",
            1,
            "smelting",
        ),
        (
            "redstone_smelting_from_haze_ice_redstone_ore",
            "eternal_starlight:haze_ice_redstone_ore",
            "minecraft:redstone",
            1,
            "smelting",
        ),
        (
            "redstone_smelting_from_voidstone_redstone_ore",
            "eternal_starlight:voidstone_redstone_ore",
            "minecraft:redstone",
            1,
            "smelting",
        ),
        (
            "saltpeter_powder_blasting_from_eternal_ice_saltpeter_ore",
            "eternal_starlight:eternal_ice_saltpeter_ore",
            "eternal_starlight:saltpeter_powder",
            1,
            "blasting",
        ),
        (
            "saltpeter_powder_blasting_from_grimstone_saltpeter_ore",
            "eternal_starlight:grimstone_saltpeter_ore",
            "eternal_starlight:saltpeter_powder",
            1,
            "blasting",
        ),
        (
            "saltpeter_powder_blasting_from_haze_ice_saltpeter_ore",
            "eternal_starlight:haze_ice_saltpeter_ore",
            "eternal_starlight:saltpeter_powder",
            1,
            "blasting",
        ),
        (
            "saltpeter_powder_blasting_from_voidstone_saltpeter_ore",
            "eternal_starlight:voidstone_saltpeter_ore",
            "eternal_starlight:saltpeter_powder",
            1,
            "blasting",
        ),
        (
            "saltpeter_powder_smelting_from_eternal_ice_saltpeter_ore",
            "eternal_starlight:eternal_ice_saltpeter_ore",
            "eternal_starlight:saltpeter_powder",
            1,
            "smelting",
        ),
        (
            "saltpeter_powder_smelting_from_grimstone_saltpeter_ore",
            "eternal_starlight:grimstone_saltpeter_ore",
            "eternal_starlight:saltpeter_powder",
            1,
            "smelting",
        ),
        (
            "saltpeter_powder_smelting_from_haze_ice_saltpeter_ore",
            "eternal_starlight:haze_ice_saltpeter_ore",
            "eternal_starlight:saltpeter_powder",
            1,
            "smelting",
        ),
        (
            "saltpeter_powder_smelting_from_voidstone_saltpeter_ore",
            "eternal_starlight:voidstone_saltpeter_ore",
            "eternal_starlight:saltpeter_powder",
            1,
            "smelting",
        ),
        (
            "starcore_blasting_from_eternal_ice_starcore_ore",
            "eternal_starlight:eternal_ice_starcore_ore",
            "eternal_starlight:starcore",
            1,
            "blasting",
        ),
        (
            "starcore_blasting_from_grimstone_starcore_ore",
            "eternal_starlight:grimstone_starcore_ore",
            "eternal_starlight:starcore",
            1,
            "blasting",
        ),
        (
            "starcore_blasting_from_haze_ice_starcore_ore",
            "eternal_starlight:haze_ice_starcore_ore",
            "eternal_starlight:starcore",
            1,
            "blasting",
        ),
        (
            "starcore_blasting_from_voidstone_starcore_ore",
            "eternal_starlight:voidstone_starcore_ore",
            "eternal_starlight:starcore",
            1,
            "blasting",
        ),
        (
            "starcore_smelting_from_eternal_ice_starcore_ore",
            "eternal_starlight:eternal_ice_starcore_ore",
            "eternal_starlight:starcore",
            1,
            "smelting",
        ),
        (
            "starcore_smelting_from_grimstone_starcore_ore",
            "eternal_starlight:grimstone_starcore_ore",
            "eternal_starlight:starcore",
            1,
            "smelting",
        ),
        (
            "starcore_smelting_from_haze_ice_starcore_ore",
            "eternal_starlight:haze_ice_starcore_ore",
            "eternal_starlight:starcore",
            1,
            "smelting",
        ),
        (
            "starcore_smelting_from_voidstone_starcore_ore",
            "eternal_starlight:voidstone_starcore_ore",
            "eternal_starlight:starcore",
            1,
            "smelting",
        ),
        (
            "starlit_diamond_blasting_from_eternal_ice_starlit_diamond_ore",
            "eternal_starlight:eternal_ice_starlit_diamond_ore",
            "eternal_starlight:starlit_diamond",
            1,
            "blasting",
        ),
        (
            "starlit_diamond_blasting_from_grimstone_starlit_diamond_ore",
            "eternal_starlight:grimstone_starlit_diamond_ore",
            "eternal_starlight:starlit_diamond",
            1,
            "blasting",
        ),
        (
            "starlit_diamond_blasting_from_haze_ice_starlit_diamond_ore",
            "eternal_starlight:haze_ice_starlit_diamond_ore",
            "eternal_starlight:starlit_diamond",
            1,
            "blasting",
        ),
        (
            "starlit_diamond_blasting_from_voidstone_starlit_diamond_ore",
            "eternal_starlight:voidstone_starlit_diamond_ore",
            "eternal_starlight:starlit_diamond",
            1,
            "blasting",
        ),
        (
            "starlit_diamond_smelting_from_eternal_ice_starlit_diamond_ore",
            "eternal_starlight:eternal_ice_starlit_diamond_ore",
            "eternal_starlight:starlit_diamond",
            1,
            "smelting",
        ),
        (
            "starlit_diamond_smelting_from_grimstone_starlit_diamond_ore",
            "eternal_starlight:grimstone_starlit_diamond_ore",
            "eternal_starlight:starlit_diamond",
            1,
            "smelting",
        ),
        (
            "starlit_diamond_smelting_from_haze_ice_starlit_diamond_ore",
            "eternal_starlight:haze_ice_starlit_diamond_ore",
            "eternal_starlight:starlit_diamond",
            1,
            "smelting",
        ),
        (
            "starlit_diamond_smelting_from_voidstone_starlit_diamond_ore",
            "eternal_starlight:voidstone_starlit_diamond_ore",
            "eternal_starlight:starlit_diamond",
            1,
            "smelting",
        ),
        (
            "voidstone_smelting_from_cobbled_voidstone",
            "eternal_starlight:cobbled_voidstone",
            "eternal_starlight:voidstone",
            1,
            "smelting",
        ),
    ];

    #[test]
    fn the_jar_cooking_recipes_of_the_carried_families_are_carried() {
        let package = package();
        // The passive tree: the station recipe tables read the game's root.
        let recipes = package.join("data/eternal_starlight/recipe");
        let mut found: Vec<String> = std::fs::read_dir(&recipes)
            .map(|entries| {
                entries
                    .flatten()
                    .filter_map(|entry| {
                        let path = entry.path();
                        (path.extension().and_then(|e| e.to_str()) == Some("json"))
                            .then(|| path.file_stem().unwrap().to_string_lossy().into_owned())
                    })
                    .collect()
            })
            .unwrap_or_default();
        found.sort();
        let mut expected: Vec<String> = COOKING_RECIPES
            .iter()
            .map(|(name, ..)| (*name).to_owned())
            .chain(CRAFTING_RECIPES.iter().map(|(name, ..)| (*name).to_owned()))
            .collect();
        expected.sort();
        assert_eq!(
            found, expected,
            "the carried recipe set is not the jar's cooking and crafting recipes whose ids the package has"
        );
        let declarations = package.join("data/eternal_starlight/horizon");
        for (name, input, output, count, kind) in COOKING_RECIPES {
            let text = std::fs::read_to_string(recipes.join(format!("{name}.json")))
                .unwrap_or_else(|_| panic!("{name} is not carried"));
            assert!(
                text.contains(&format!("\"type\": \"minecraft:{kind}\"")),
                "{name} is not a {kind} recipe: {text}"
            );
            assert!(
                text.contains(&format!("\"ingredient\": \"{input}\"")),
                "{name}'s ingredient is not 26.3's bare id ({input}): {text}"
            );
            assert!(
                text.contains(&format!("\"id\": \"{output}\"")),
                "{name} does not result in {output}: {text}"
            );
            assert!(
                text.contains(&format!("\"count\": {count}")),
                "{name} does not result in a count of {count}: {text}"
            );
            for id in [input, output] {
                let Some(name) = id.strip_prefix("eternal_starlight:") else {
                    continue;
                };
                assert!(
                    declarations.join(format!("block/{name}.json")).is_file()
                        || declarations.join(format!("item/{name}.json")).is_file(),
                    "{id} is named by a recipe but not declared: the recipe would never craft"
                );
            }
        }
    }

    /// The jar's crafting-table recipes the deepsilver family completes: the
    /// compacting recipes (ingot <-> nuggets, ingot <-> block, raw <-> raw block)
    /// and the vanilla-output shaped recipes keyed on the jar's
    /// `c:ingots/deepsilver` tag (bucket, cauldron, shears, shield), plus the
    /// bars and grate recipes (the bars from ingots, the grate from the block,
    /// shaped and stonecutting).
    ///
    /// 1.21.1's ingredient objects are one field 26.3 no longer reads the same
    /// way: `{"item": id}` becomes the bare id string and `{"tag": tag}` becomes
    /// `"#tag"` (the pin's ingredient parser reads a string, a string list or a
    /// typed object). The pattern and the result keep the jar's shape; a
    /// stonecutting recipe has a single `ingredient` instead of a `key`.
    ///
    /// `tripwire_hook_from_deepsilver_ingot` is not here: its `c:rods/wooden`
    /// tag ships neither in the jar nor in the game, so it could never craft -
    /// notes.md records the gap.
    const CRAFTING_RECIPES: [(&str, &str, &str, u32, &[&str]); 15] = [
        (
            "bucket_from_deepsilver_ingot",
            "crafting_shaped",
            "minecraft:bucket",
            1,
            &["#c:ingots/deepsilver"],
        ),
        (
            "cauldron_from_deepsilver_ingot",
            "crafting_shaped",
            "minecraft:cauldron",
            1,
            &["#c:ingots/deepsilver"],
        ),
        (
            "deepsilver_bars",
            "crafting_shaped",
            "eternal_starlight:deepsilver_bars",
            16,
            &["eternal_starlight:deepsilver_ingot"],
        ),
        (
            "deepsilver_block",
            "crafting_shaped",
            "eternal_starlight:deepsilver_block",
            1,
            &["eternal_starlight:deepsilver_ingot"],
        ),
        (
            "deepsilver_grate",
            "crafting_shaped",
            "eternal_starlight:deepsilver_grate",
            4,
            &["eternal_starlight:deepsilver_block"],
        ),
        (
            "deepsilver_grate_from_deepsilver_block_stonecutting",
            "stonecutting",
            "eternal_starlight:deepsilver_grate",
            4,
            &["eternal_starlight:deepsilver_block"],
        ),
        (
            "deepsilver_ingot_from_deepsilver_block",
            "crafting_shapeless",
            "eternal_starlight:deepsilver_ingot",
            9,
            &["eternal_starlight:deepsilver_block"],
        ),
        (
            "deepsilver_ingot_from_nuggets",
            "crafting_shaped",
            "eternal_starlight:deepsilver_ingot",
            1,
            &["eternal_starlight:deepsilver_nugget"],
        ),
        (
            "deepsilver_nugget",
            "crafting_shapeless",
            "eternal_starlight:deepsilver_nugget",
            9,
            &["eternal_starlight:deepsilver_ingot"],
        ),
        (
            "raw_deepsilver_block",
            "crafting_shaped",
            "eternal_starlight:raw_deepsilver_block",
            1,
            &["eternal_starlight:raw_deepsilver"],
        ),
        (
            "raw_deepsilver_from_raw_deepsilver_block",
            "crafting_shapeless",
            "eternal_starlight:raw_deepsilver",
            9,
            &["eternal_starlight:raw_deepsilver_block"],
        ),
        (
            "shears_from_deepsilver_ingot",
            "crafting_shaped",
            "minecraft:shears",
            1,
            &["#c:ingots/deepsilver"],
        ),
        (
            "shield_from_deepsilver_ingot",
            "crafting_shaped",
            "minecraft:shield",
            1,
            &["#c:ingots/deepsilver", "#minecraft:planks"],
        ),
        (
            "starcore_block",
            "crafting_shaped",
            "eternal_starlight:starcore_block",
            1,
            &["eternal_starlight:starcore"],
        ),
        (
            "starcore_from_starcore_block",
            "crafting_shapeless",
            "eternal_starlight:starcore",
            9,
            &["eternal_starlight:starcore_block"],
        ),
    ];

    #[test]
    fn the_jar_crafting_recipes_of_the_carried_families_are_carried() {
        let package = package();
        // The passive tree: the station recipe tables read the game's root.
        let recipes = package.join("data/eternal_starlight/recipe");
        let declarations = package.join("data/eternal_starlight/horizon");
        for (name, kind, output, count, ingredients) in CRAFTING_RECIPES {
            let text = std::fs::read_to_string(recipes.join(format!("{name}.json")))
                .unwrap_or_else(|_| panic!("{name} is not carried"));
            assert!(
                text.contains(&format!("\"type\": \"minecraft:{kind}\"")),
                "{name} is not a {kind} recipe: {text}"
            );
            assert!(
                text.contains(&format!("\"id\": \"{output}\"")),
                "{name} does not result in {output}: {text}"
            );
            assert!(
                text.contains(&format!("\"count\": {count}")),
                "{name} does not result in a count of {count}: {text}"
            );
            for ingredient in ingredients {
                let needle = format!("\"{ingredient}\"");
                assert!(
                    text.contains(&needle),
                    "{name} does not name {ingredient}: {text}"
                );
            }
            // A mod id the recipe names must be declared, or the recipe never crafts.
            let named = std::iter::once(output)
                .chain(ingredients.iter().map(|i| i.trim_start_matches('#')));
            for id in named {
                let Some(name) = id.strip_prefix("eternal_starlight:") else {
                    continue;
                };
                assert!(
                    declarations.join(format!("block/{name}.json")).is_file()
                        || declarations.join(format!("item/{name}.json")).is_file(),
                    "{id} is named by a recipe but not declared: the recipe would never craft"
                );
            }
        }
    }

    /// The deepsilver material family: the ingot, the two blocks it compacts
    /// into, and the `c:ingots/deepsilver` item tag the jar's shaped recipes key
    /// on. All three are plain declarations (`new Item(new Item.Properties())`,
    /// `ofFullCopy(IRON_BLOCK|RAW_IRON_BLOCK).strength(5.0F, 3.5F)` at the
    /// upstream clone e5e69cc: ESItems.java:782, ESBlocks.java:825-826), so the
    /// templates are the vanilla items/blocks they copy.
    #[test]
    fn the_deepsilver_family_is_carried() {
        let package = package();
        let lang =
            std::fs::read_to_string(package.join("assets/eternal_starlight/lang/en_us.json"))
                .expect("the carried lang file is read");
        // The ingot: every deepsilver recipe is dead data without it.
        let declaration = std::fs::read_to_string(
            package.join("data/eternal_starlight/horizon/item/deepsilver_ingot.json"),
        )
        .expect(
            "the item deepsilver_ingot is not declared: every deepsilver recipe would never craft",
        );
        assert!(
            declaration.contains("\"template\""),
            "deepsilver_ingot is not a template item: {declaration}"
        );
        for path in [
            "assets/eternal_starlight/items/deepsilver_ingot.json",
            "assets/eternal_starlight/models/item/deepsilver_ingot.json",
            "assets/eternal_starlight/textures/item/deepsilver_ingot.png",
        ] {
            assert!(
                package.join(path).is_file(),
                "deepsilver_ingot is missing {path}"
            );
        }
        assert!(
            lang.contains("\"item.eternal_starlight.deepsilver_ingot\""),
            "deepsilver_ingot has no carried name"
        );
        // The two blocks: their declaration is the vanilla block they copy plus
        // the mod's strength(5.0F, 3.5F), and their assets, item model and loot
        // ride the block carry.
        for (block, template) in [
            ("deepsilver_block", "minecraft:iron_block"),
            ("raw_deepsilver_block", "minecraft:raw_iron_block"),
        ] {
            let declaration = std::fs::read_to_string(
                package.join(format!("data/eternal_starlight/horizon/block/{block}.json")),
            )
            .unwrap_or_else(|_| panic!("the block {block} is not declared"));
            assert!(
                declaration.contains(&format!("\"template\": \"{template}\"")),
                "{block} does not copy {template}: {declaration}"
            );
            assert!(
                declaration.contains("\"hardness\": 5.0")
                    && declaration.contains("\"explosion_resistance\": 3.5"),
                "{block} lost the mod's strength(5.0F, 3.5F): {declaration}"
            );
            for path in [
                format!("assets/eternal_starlight/blockstates/{block}.json"),
                format!("assets/eternal_starlight/models/block/{block}.json"),
                format!("assets/eternal_starlight/items/{block}.json"),
                format!("assets/eternal_starlight/textures/block/{block}.png"),
                format!(
                    "assets/eternal_starlight/datapack/data/eternal_starlight/loot_table/blocks/{block}.json"
                ),
            ] {
                assert!(package.join(&path).is_file(), "{block} is missing {path}");
            }
            assert!(
                lang.contains(&format!("\"block.eternal_starlight.{block}\"")),
                "{block} has no carried name"
            );
        }
        // The tag: the jar's c:ingots/deepsilver names the ingot, and only
        // carried items (a tag entry for a missing item drops the whole tag).
        let tag = std::fs::read_to_string(
            pack_root().join("data/c/tags/item/ingots/deepsilver.json"),
        )
        .expect("the c:ingots/deepsilver tag is not carried: the shaped recipes would never match");
        assert!(
            tag.contains("\"eternal_starlight:deepsilver_ingot\""),
            "c:ingots/deepsilver does not name the ingot: {tag}"
        );
    }

    /// The deepsilver bars and grate: `IronBarsBlock(ofFullCopy(IRON_BARS).strength(5.0F, 3.5F))`
    /// and `WaterloggedTransparentBlock(ofFullCopy(COPPER_GRATE).strength(5.0F, 3.5F)
    /// .mapColor(METAL))` (ESBlocks.java:827-828 at the upstream clone e5e69cc), so the
    /// declarations copy the vanilla blocks and override their strength. The bars' item
    /// model is the jar's generated one (its parent is vanilla's `item/generated`, not
    /// its block model), so the carry keeps that model and the item definition names it;
    /// the grate's item model parents its block model.
    #[test]
    fn the_deepsilver_bars_and_grate_family_is_carried() {
        let package = package();
        let lang =
            std::fs::read_to_string(package.join("assets/eternal_starlight/lang/en_us.json"))
                .expect("the carried lang file is read");
        for (block, template) in [
            ("deepsilver_bars", "minecraft:iron_bars"),
            ("deepsilver_grate", "minecraft:copper_grate"),
        ] {
            let declaration = std::fs::read_to_string(
                package.join(format!("data/eternal_starlight/horizon/block/{block}.json")),
            )
            .unwrap_or_else(|_| panic!("the block {block} is not declared"));
            assert!(
                declaration.contains(&format!("\"template\": \"{template}\"")),
                "{block} does not copy {template}: {declaration}"
            );
            assert!(
                declaration.contains("\"hardness\": 5.0")
                    && declaration.contains("\"explosion_resistance\": 3.5"),
                "{block} lost the mod's strength(5.0F, 3.5F): {declaration}"
            );
            if block == "deepsilver_grate" {
                // ESBlocks.java:827 overrides copper's colour with MapColor.METAL.
                assert!(
                    declaration.contains("\"map_color\": 6"),
                    "the grate lost MapColor.METAL: {declaration}"
                );
            }
            for path in [
                format!("assets/eternal_starlight/blockstates/{block}.json"),
                format!("assets/eternal_starlight/items/{block}.json"),
                format!("assets/eternal_starlight/textures/block/{block}.png"),
                format!(
                    "assets/eternal_starlight/datapack/data/eternal_starlight/loot_table/blocks/{block}.json"
                ),
            ] {
                assert!(package.join(&path).is_file(), "{block} is missing {path}");
            }
            assert!(
                lang.contains(&format!("\"block.eternal_starlight.{block}\"")),
                "{block} has no carried name"
            );
        }
        // The bars' six-model multipart closure is carried.
        for model in [
            "deepsilver_bars_post",
            "deepsilver_bars_post_ends",
            "deepsilver_bars_cap",
            "deepsilver_bars_cap_alt",
            "deepsilver_bars_side",
            "deepsilver_bars_side_alt",
        ] {
            let path = format!("assets/eternal_starlight/models/block/{model}.json");
            assert!(package.join(&path).is_file(), "the bars are missing {path}");
        }
        // The jar's item model for the bars is generated from the block texture; a
        // definition pointing at the block's post model would show a cross instead.
        let item = std::fs::read_to_string(
            package.join("assets/eternal_starlight/items/deepsilver_bars.json"),
        )
        .expect("the bars item definition is carried");
        assert!(
            item.contains("eternal_starlight:item/deepsilver_bars"),
            "the bars item does not name its generated model: {item}"
        );
        assert!(
            package
                .join("assets/eternal_starlight/models/item/deepsilver_bars.json")
                .is_file(),
            "the bars' generated item model is not carried"
        );
        // The jar tags both blocks with the pickaxe and the iron tool requirement.
        let tags = package.join("data/minecraft/tags/block");
        for tag in ["mineable/pickaxe", "needs_iron_tool"] {
            let text = std::fs::read_to_string(tags.join(format!("{tag}.json")))
                .unwrap_or_else(|_| panic!("the mining tag {tag} is not carried"));
            for block in ["deepsilver_bars", "deepsilver_grate"] {
                assert!(
                    text.contains(&format!("\"eternal_starlight:{block}\"")),
                    "{tag} does not name {block}: no tool would be correct for it"
                );
            }
        }
    }

    /// The ice family's `SoundType.GLASS` and `MapColor.ICE` are declaration fields at
    /// this pin (`sounds` names a vanilla block's sound set, `map_color` a MapColor id):
    /// carried from ESBlocks.java, not dropped. `MAP_COLORS[5]` is 0xA0A0FF, MapColor.ICE.
    #[test]
    fn the_ice_family_sounds_and_maps_like_ice() {
        let declarations = package().join("data/eternal_starlight/horizon/block");
        for block in [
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
        ] {
            let text = std::fs::read_to_string(declarations.join(format!("{block}.json")))
                .unwrap_or_else(|_| panic!("{block} is not declared"));
            assert!(
                text.contains("\"sounds\": \"minecraft:glass\""),
                "{block} lost the mod's SoundType.GLASS: {text}"
            );
            assert!(
                text.contains("\"map_color\": 5"),
                "{block} lost the mod's MapColor.ICE: {text}"
            );
        }
        // A block outside the family keeps its template's sound and colour.
        let plain = std::fs::read_to_string(declarations.join("grimstone.json"))
            .expect("grimstone is declared");
        assert!(
            !plain.contains("map_color") && !plain.contains("sounds"),
            "grimstone carries an override the mod does not declare: {plain}"
        );
    }

    /// Every carried `*_ore` declaration has an experience entry, and the table
    /// names nothing else: the part is attached per table row, so a new ore from
    /// a later carry cannot silently keep the engine's name-based fallback (0).
    #[test]
    fn every_carried_ore_is_in_the_experience_table() {
        let declarations = package().join("data/eternal_starlight/horizon/block");
        let mut ores = 0;
        for entry in std::fs::read_dir(&declarations).expect("the block declarations are carried") {
            let path = entry.expect("a declaration").path();
            let name = path
                .file_stem()
                .expect("a file name")
                .to_string_lossy()
                .into_owned();
            if !name.ends_with("_ore") {
                continue;
            }
            ores += 1;
            let id = format!("eternal_starlight:{name}");
            assert!(
                crate::runtime::ore_experience(&id).is_some(),
                "{id} is carried but has no experience entry: its drop would be the \
                 name-based fallback (0)"
            );
        }
        assert_eq!(
            ores,
            crate::runtime::ORE_EXPERIENCE.len(),
            "the table names an ore the carry does not ship"
        );
    }

    /// The jar's mining-tag entries the carry now writes: a carried block in no
    /// `mineable/<tool>` tag has no correct tool, so a `requiresCorrectToolForDrops`
    /// block never drops and awards no experience. Every ore is in one mineable
    /// tag, and every tag entry names a declared block (a missing required entry
    /// drops the whole tag).
    #[test]
    fn the_carried_blocks_are_in_the_jars_mining_tags() {
        // Passive, not in the world pack: the item tool rules read the game's
        // own block tags (notes.md).
        let tags = package().join("data/minecraft/tags/block");
        let mut mineable = String::new();
        for tool in ["pickaxe", "shovel"] {
            let path = tags.join(format!("mineable/{tool}.json"));
            let text = std::fs::read_to_string(path)
                .unwrap_or_else(|_| panic!("the {tool} mining tag is carried"));
            mineable.push_str(&text);
        }
        for ore in crate::runtime::ORE_EXPERIENCE {
            assert!(
                mineable.contains(&format!("\"{}\"", ore.block)),
                "{} is in no mineable tag: no tool is correct, so it would drop nothing",
                ore.block
            );
        }
        let declarations = package().join("data/eternal_starlight/horizon/block");
        for tag in [
            "mineable/pickaxe",
            "mineable/shovel",
            "needs_iron_tool",
            "needs_stone_tool",
        ] {
            let text = std::fs::read_to_string(tags.join(format!("{tag}.json")))
                .unwrap_or_else(|_| panic!("the mining tag {tag} is not carried"));
            let mut rest = text.as_str();
            let mut named = 0;
            while let Some(at) = rest.find("\"eternal_starlight:") {
                let tail = &rest[at + 1..];
                let end = tail.find('"').expect("a closed string");
                let id = &tail[..end];
                let name = id.trim_start_matches("eternal_starlight:");
                assert!(
                    declarations.join(format!("{name}.json")).is_file(),
                    "{tag} names {id}, which the package does not declare: the tag would drop"
                );
                named += 1;
                rest = &tail[end..];
            }
            assert!(named > 0, "{tag} names no carried block");
        }
        // `raw_deepsilver_block` copies `minecraft:raw_iron_block`, which requires
        // a correct tool, but the jar tags it nowhere: with no entry it breaks by
        // hand and drops nothing (0.2.21 measured the same on the ores). The carry
        // adds it to its template family's tags (campaign fix, notes.md "Upstream
        // defects fixed").
        for tag in ["mineable/pickaxe", "needs_stone_tool"] {
            let text = std::fs::read_to_string(tags.join(format!("{tag}.json")))
                .unwrap_or_else(|_| panic!("the mining tag {tag} is not carried"));
            assert!(
                text.contains("\"eternal_starlight:raw_deepsilver_block\""),
                "{tag} does not name raw_deepsilver_block: it would drop nothing"
            );
        }
    }

    /// The jar's other vanilla block tags the carry writes, filtered to the
    /// carried blocks: `#dirt` and `#sand` reach vanilla behaviour through
    /// `#substrate_overworld`/`#supports_cactus` (sugar cane, cactus, huge
    /// mushrooms), and the rest are read by their own systems. A tag entry
    /// naming a block the package does not carry drops the whole tag, so every
    /// named id must be declared, and every carried member the jar names must
    /// be kept, in the jar's order.
    #[test]
    fn the_carried_blocks_are_in_the_jars_other_vanilla_tags() {
        let tags = package().join("data/minecraft/tags/block");
        let declarations = package().join("data/eternal_starlight/horizon/block");
        // tag -> the carried members the jar names, in the jar's order.
        let expected: [(&str, &[&str]); 8] = [
            (
                "dirt",
                &[
                    "nightfall_mud",
                    "glowing_nightfall_mud",
                    "nightfall_dirt",
                    "nightfall_grass_block",
                    "fantasy_grass_block",
                ],
            ),
            ("sand", &["twilight_sand"]),
            (
                "animals_spawnable_on",
                &[
                    "nightfall_mud",
                    "glowing_nightfall_mud",
                    "nightfall_dirt",
                    "nightfall_grass_block",
                    "fantasy_grass_block",
                ],
            ),
            ("smelts_to_glass", &["twilight_sand"]),
            (
                "mushroom_grow_block",
                &["nightfall_dirt", "nightfall_grass_block"],
            ),
            (
                "mangrove_logs_can_grow_through",
                &["nightfall_mud", "fantasy_grass_block"],
            ),
            (
                "mangrove_roots_can_grow_through",
                &["nightfall_mud", "fantasy_grass_block"],
            ),
            (
                "beacon_base_blocks",
                &["starcore_block", "deepsilver_block"],
            ),
        ];
        for (tag, members) in expected {
            let text = std::fs::read_to_string(tags.join(format!("{tag}.json")))
                .unwrap_or_else(|_| panic!("the vanilla tag {tag} is not carried"));
            let mut named = Vec::new();
            let mut rest = text.as_str();
            while let Some(at) = rest.find("\"eternal_starlight:") {
                let tail = &rest[at + 1..];
                let end = tail.find('"').expect("a closed string");
                named.push(
                    tail[..end]
                        .trim_start_matches("eternal_starlight:")
                        .to_owned(),
                );
                rest = &tail[end..];
            }
            assert_eq!(named, members, "{tag} is not the jar's carried members");
            for name in &named {
                assert!(
                    declarations.join(format!("{name}.json")).is_file(),
                    "{tag} names {name}, which the package does not declare: the tag would drop"
                );
            }
        }
        // `dirt` feeds two readers: the level's survival rules (the passive copy
        // above) and the huge-mushroom feature's can_place_on (the generator's
        // world-pack tags), so both trees carry it, byte-identical.
        let passive = std::fs::read(tags.join("dirt.json")).expect("the passive dirt tag");
        let packed = std::fs::read(pack_root().join("data/minecraft/tags/block/dirt.json"))
            .expect("the pack's dirt tag");
        assert_eq!(
            packed, passive,
            "the pack's dirt differs from the passive one: the two readers would disagree"
        );
    }

    /// A block outside vanilla's motion-blocking heightmap tags is air to
    /// OCEAN_FLOOR and MOTION_BLOCKING, so the ore stage's floor precheck and
    /// `freeze_top_layer` see an empty column. Measured at 7ec3f5b: the
    /// dimension's OCEAN_FLOOR read 27 where its surface is 64, an ore at
    /// y 20..40 placed nothing while the same ore at -64..-40 placed 142
    /// blocks, and a geode (which reads no heightmap) placed 891 amethyst.
    /// Every declared block is a full cube, so every one joins both tags; a
    /// tag entry the registry does not know would drop the whole tag.
    #[test]
    fn every_declared_block_is_motion_blocking() {
        let declarations = package().join("data/eternal_starlight/horizon/block");
        let mut declared: Vec<String> = std::fs::read_dir(&declarations)
            .expect("the block declarations are carried")
            .map(|entry| {
                entry
                    .expect("a declaration")
                    .path()
                    .file_stem()
                    .expect("a file name")
                    .to_string_lossy()
                    .into_owned()
            })
            .collect();
        declared.sort();
        assert!(!declared.is_empty(), "no block declaration is carried");
        let tags = pack_root().join("data/minecraft/tags/block");
        for tag in [
            "blocks_motion_in_heightmap",
            "blocks_motion_in_heightmap_no_leaves",
        ] {
            let text =
                std::fs::read_to_string(tags.join(format!("{tag}.json"))).unwrap_or_else(|_| {
                    panic!("the pack is missing {tag}: a heightmap treats the mod's terrain as air")
                });
            for block in &declared {
                assert!(
                    text.contains(&format!("\"eternal_starlight:{block}\"")),
                    "{tag} does not name {block}: {text}"
                );
            }
            let mut named = Vec::new();
            let mut rest = text.as_str();
            while let Some(at) = rest.find("\"eternal_starlight:") {
                let tail = &rest[at + 1..];
                let end = tail.find('"').expect("a closed string");
                named.push(
                    tail[..end]
                        .trim_start_matches("eternal_starlight:")
                        .to_owned(),
                );
                rest = &tail[end..];
            }
            named.sort();
            assert_eq!(
                named, declared,
                "{tag} names blocks the registry does not declare (a missing entry drops the tag)"
            );
        }
    }

    /// The starcore material family: `starcore_block` is
    /// `new StarcoreBlock(ofFullCopy(Blocks.DIAMOND_BLOCK).mapColor(MapColor.COLOR_ORANGE)
    /// .lightLevel(state -> 10))` (ESBlocks.java:423 at the upstream clone e5e69cc) and
    /// `blazing_starcore_block` is `new BlazingStarcoreBlock(ofFullCopy(Blocks.DIAMOND_BLOCK)
    /// .mapColor(MapColor.COLOR_ORANGE).lightLevel(state -> 12))` (:424), so both declarations
    /// copy the diamond block, keep the mod's light emission and its orange map colour
    /// (`MAP_COLORS[15]` is 0xD87F33, MapColor.COLOR_ORANGE). The starcore's two compacting
    /// recipes (`starcore_block`, `starcore_from_starcore_block`) ride the crafting carry, and
    /// the eight starcore cooking recipes were already carried. The custom class also absorbs
    /// nearby lava and becomes `blazing_starcore_block`: that behaviour is the block part in
    /// `src/starcore.rs`. The blazing block's own class behaviour (water turns it back into
    /// starcore, a pickaxe turns it into starcore_light) is a recorded gap.
    #[test]
    fn the_starcore_family_is_carried() {
        let package = package();
        let lang =
            std::fs::read_to_string(package.join("assets/eternal_starlight/lang/en_us.json"))
                .expect("the carried lang file is read");
        for (block, light, tags) in [
            (
                "starcore_block",
                10,
                &["mineable/pickaxe", "beacon_base_blocks"][..],
            ),
            ("blazing_starcore_block", 12, &["mineable/pickaxe"][..]),
        ] {
            let declaration = std::fs::read_to_string(
                package.join(format!("data/eternal_starlight/horizon/block/{block}.json")),
            )
            .unwrap_or_else(|_| panic!("the block {block} is not declared"));
            assert!(
                declaration.contains("\"template\": \"minecraft:diamond_block\""),
                "{block} does not copy the diamond block: {declaration}"
            );
            assert!(
                declaration.contains(&format!("\"light\": {light}")),
                "{block} lost the mod's lightLevel({light}): {declaration}"
            );
            assert!(
                declaration.contains("\"map_color\": 15"),
                "{block} lost MapColor.COLOR_ORANGE: {declaration}"
            );
            for path in [
                format!("assets/eternal_starlight/blockstates/{block}.json"),
                format!("assets/eternal_starlight/models/block/{block}.json"),
                format!("assets/eternal_starlight/items/{block}.json"),
                format!("assets/eternal_starlight/textures/block/{block}.png"),
                format!(
                    "assets/eternal_starlight/datapack/data/eternal_starlight/loot_table/blocks/{block}.json"
                ),
            ] {
                assert!(package.join(&path).is_file(), "{block} is missing {path}");
            }
            assert!(
                lang.contains(&format!("\"block.eternal_starlight.{block}\"")),
                "{block} has no carried name"
            );
            // The jar tags it with the pickaxe (the beacon base only for the
            // starcore); a carried block outside the mining tag has no correct
            // tool and drops nothing.
            let tag_root = package.join("data/minecraft/tags/block");
            for tag in tags {
                let text = std::fs::read_to_string(tag_root.join(format!("{tag}.json")))
                    .unwrap_or_else(|_| panic!("the tag {tag} is not carried"));
                assert!(
                    text.contains(&format!("\"eternal_starlight:{block}\"")),
                    "{tag} does not name {block}: {text}"
                );
            }
        }
        let light = "starcore_light";
        let declaration = std::fs::read_to_string(
            package.join(format!("data/eternal_starlight/horizon/block/{light}.json")),
        )
        .unwrap_or_else(|_| panic!("the block {light} is not declared"));
        assert!(
            declaration.contains("\"template\": \"minecraft:sea_lantern\""),
            "{light} does not use the plain-Block sea_lantern template: {declaration}"
        );
        assert!(
            declaration.contains("\"light\": 15"),
            "{light} lost the mod's lightLevel(15): {declaration}"
        );
        assert!(
            declaration.contains("\"sounds\": \"minecraft:stone\""),
            "{light} lost the jar's SoundType.STONE: {declaration}"
        );
        assert!(
            declaration.contains("\"map_color\": 18"),
            "{light} lost the jar's MapColor.COLOR_YELLOW: {declaration}"
        );
        for path in [
            format!("assets/eternal_starlight/blockstates/{light}.json"),
            format!("assets/eternal_starlight/models/block/{light}.json"),
            format!("assets/eternal_starlight/items/{light}.json"),
            format!("assets/eternal_starlight/textures/block/{light}.png"),
            format!(
                "assets/eternal_starlight/datapack/data/eternal_starlight/loot_table/blocks/{light}.json"
            ),
        ] {
            assert!(package.join(&path).is_file(), "{light} is missing {path}");
        }
        assert!(
            lang.contains(&format!("\"block.eternal_starlight.{light}\"")),
            "{light} has no carried name"
        );
        let pickaxe = std::fs::read_to_string(
            package.join("data/minecraft/tags/block/mineable/pickaxe.json"),
        )
        .expect("the pickaxe tag is carried");
        assert!(
            pickaxe.contains(&format!("\"eternal_starlight:{light}\"")),
            "mineable/pickaxe does not name {light}: {pickaxe}"
        );
    }

    #[test]
    fn the_passive_data_tree_holds_only_registry_declarations() {
        let data = package().join("data");
        let found = files(&data);
        assert!(!found.is_empty(), "the package carries no data tree");
        for path in found {
            let shown = path.display();
            // The mining tags stay passive: the item tool rules read the
            // game's own block tags, not a world's data packs (notes.md). The
            // recipes stay passive too: the station recipe tables load from
            // the game's root at startup.
            assert!(
                path.starts_with("eternal_starlight/horizon")
                    || path.starts_with("eternal_starlight/recipe")
                    || path.starts_with("minecraft/tags/block"),
                "a stray file in the passive data tree: {shown}"
            );
        }
    }
}

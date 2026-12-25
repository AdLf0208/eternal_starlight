//! Eternal Starlight's worldgen logic: the parameter table's nearest-point
//! answer, the position-derived climate the SDK's `BiomeSource` is given, and
//! the surface each slice biome's material rule lays down.
//!
//! The jar's `eternal_starlight:multi_noise` source is a Java type
//! (`ESBiomeSource`), so the port answers from Rust: `nearest` is vanilla's
//! `Climate.ParameterList.findValue` distance over the rows `table.rs` copies
//! out of the jar, and `climate_at` supplies the climate the game would have
//! sampled. The SDK's `BiomeSource::noise_biome` hands us a quart cell and a
//! seed and nothing else — there is no climate sampler on the mod side — so the
//! climate is a deterministic value noise of the cell, independent of the seed.
//! That is this slice's stated simplification; `notes.md` carries it.

/// The six climate axes, in the order a [`Row`]'s axes are stored.
pub const AXES: usize = 6;

/// One row of the jar's `biome_data_parameters` table: the biome it selects and
/// one interval index per axis (see [`INTERVALS`]). `offset` is the row's own
/// `Climate.ParameterPoint.offset`; every one of the slice's rows is `0.0` in
/// the jar, which `tools/gen_table.py` refuses to copy otherwise.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Row {
    /// Index into [`BIOMES`].
    pub biome: u8,
    /// Interval index per axis, in [`AXES`] order.
    pub axes: [u8; AXES],
    /// The point's `offset`, 0 to 1.
    pub offset: f32,
}

/// A sampled climate, as vanilla's `Climate.TargetPoint` carries it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Climate {
    /// `temperature`, -2 to 2.
    pub temperature: f32,
    /// `humidity`, -2 to 2.
    pub humidity: f32,
    /// `continentalness`, -2 to 2.
    pub continentalness: f32,
    /// `erosion`, -2 to 2.
    pub erosion: f32,
    /// `depth`, -2 to 2.
    pub depth: f32,
    /// `weirdness`, -2 to 2.
    pub weirdness: f32,
}

/// `Climate.Parameter.distance`: zero inside the interval, otherwise how far
/// outside it `value` is.
pub fn axis_distance(interval: (f32, f32), value: f32) -> f32 {
    let (min, max) = interval;
    if value < min {
        min - value
    } else if value > max {
        value - max
    } else {
        0.0
    }
}

/// `Climate.ParameterPoint.distance`: one [`axis_distance`] per axis plus the
/// row's own `offset`.
pub fn distance(row: &Row, climate: &Climate) -> f32 {
    let values = [
        climate.temperature,
        climate.humidity,
        climate.continentalness,
        climate.erosion,
        climate.depth,
        climate.weirdness,
    ];
    let mut total = row.offset;
    for (axis, value) in values.iter().enumerate() {
        let interval = super::table::INTERVALS[axis][row.axes[axis] as usize];
        total += axis_distance(interval, *value);
    }
    total
}

/// The row whose climate is nearest `climate`, first in table order on a tie:
/// vanilla's `Climate.ParameterList.findValue`.
pub fn nearest(climate: &Climate) -> u16 {
    let mut best = 0u16;
    let mut best_distance = f32::INFINITY;
    for (index, row) in super::table::ROWS.iter().enumerate() {
        let candidate = distance(row, climate);
        if candidate < best_distance {
            best_distance = candidate;
            best = index as u16;
        }
    }
    best
}

/// How many lattice steps each climate axis is quantised to.
pub const LATTICE: usize = 16;

/// The interval each varying axis covers: the union of the carried biomes' own
/// ranges, taken from the jar's table. Erosion, depth and weirdness stay at 0,
/// which every carried biome covers. Continentalness reaches -1.2: starlit_sky's
/// outer row spans -1.2..-1.05 (the first four biomes cover -0.19..1.0, icy_sea
/// -0.455..1.0). Widening it remaps every axis step; the origin cell moved from
/// the starlight taiga to the icy sea and the lattice agreement with the jar's
/// full table went 56.0 % -> 37.3 % (measured, notes.md).
pub const CONTINENTALNESS: (f32, f32) = (-1.2, 1.0);
/// The temperature range the carried biomes cover.
pub const TEMPERATURE: (f32, f32) = (-1.0, 1.0);
/// The humidity range the carried biomes cover.
pub const HUMIDITY: (f32, f32) = (-1.0, 1.0);

/// The climate of one lattice cell, by its three axis steps.
pub fn lattice_climate(continentalness: usize, temperature: usize, humidity: usize) -> Climate {
    Climate {
        temperature: axis_value(TEMPERATURE, temperature),
        humidity: axis_value(HUMIDITY, humidity),
        continentalness: axis_value(CONTINENTALNESS, continentalness),
        erosion: 0.0,
        depth: 0.0,
        weirdness: 0.0,
    }
}

/// Where lattice step `step` sits on `range`; the ends are exactly the range's.
fn axis_value(range: (f32, f32), step: usize) -> f32 {
    let t = step.min(LATTICE - 1) as f32 / (LATTICE - 1) as f32;
    range.0 * (1.0 - t) + range.1 * t
}

/// The lattice step a value of `range` is nearest to.
fn axis_step(range: (f32, f32), value: f32) -> usize {
    let t =
        ((value.clamp(range.0, range.1) - range.0) / (range.1 - range.0)) * (LATTICE - 1) as f32;
    (t.round() as usize).min(LATTICE - 1)
}

/// The climate at quart cell `quart` (`[x, y, z]`, each a block position >> 2).
///
/// A value noise of the cell's `x` and `z` over [`NOISE_CELL`]-sized cells, one
/// draw per axis: the same cell always gives the same climate, and the seed is
/// not an input because the SDK gives the source no climate sampler to read the
/// seeded noise from.
pub fn climate_at(quart: [i32; 3]) -> Climate {
    let [x, _, z] = quart;
    Climate {
        temperature: map_axis(TEMPERATURE, noise(x, z, NOISE_CELL, SALT_TEMPERATURE)),
        humidity: map_axis(HUMIDITY, noise(x, z, NOISE_CELL, SALT_HUMIDITY)),
        continentalness: map_axis(
            CONTINENTALNESS,
            noise(x, z, NOISE_CELL, SALT_CONTINENTALNESS),
        ),
        erosion: 0.0,
        depth: 0.0,
        weirdness: 0.0,
    }
}

/// Where `t` (0 to 1) sits on `range`; the ends are exactly the range's.
fn map_axis(range: (f32, f32), t: f32) -> f32 {
    range.0 * (1.0 - t) + range.1 * t
}

/// Quart cells per value-noise cell: 16 quads is 64 blocks.
pub const NOISE_CELL: i32 = 16;

const SALT_TEMPERATURE: u64 = 0x7e4a_1c6b_90d3_f215;
const SALT_HUMIDITY: u64 = 0x1b93_5f0c_2a7e_64d8;
const SALT_CONTINENTALNESS: u64 = 0xc05a_9e37_4b16_88f2;

fn smooth(t: f32) -> f32 {
    t * t * (3.0 - 2.0 * t)
}

fn lerp(a: f32, b: f32, t: f32) -> f32 {
    a * (1.0 - t) + b * t
}

/// Quads per terrain-noise cell: 8 quads is 32 blocks.
pub const TERRAIN_CELL: i32 = 8;

/// A seeded value noise in -1..1 over [`TERRAIN_CELL`] quads: the height
/// variance's draw. The seed is the level's, so a world's hills are its own.
fn seeded_noise(x: i32, z: i32, seed: i64) -> f32 {
    let salt = (seed as u64)
        .wrapping_mul(0x9e37_79b9_7f4a_7c15)
        .rotate_left(17)
        ^ 0x0005_deec_e66d;
    2.0 * noise(x, z, TERRAIN_CELL, salt) - 1.0
}

/// A two-dimensional value noise in 0..1 over cells `cell` quads wide.
fn noise(x: i32, z: i32, cell: i32, salt: u64) -> f32 {
    let x0 = x.div_euclid(cell);
    let z0 = z.div_euclid(cell);
    let fx = smooth(x.rem_euclid(cell) as f32 / cell as f32);
    let fz = smooth(z.rem_euclid(cell) as f32 / cell as f32);
    let corners = [
        hash(x0, z0, salt),
        hash(x0 + 1, z0, salt),
        hash(x0, z0 + 1, salt),
        hash(x0 + 1, z0 + 1, salt),
    ];
    lerp(
        lerp(corners[0], corners[1], fx),
        lerp(corners[2], corners[3], fx),
        fz,
    )
}

/// A lattice corner's pseudo-random value in 0..1 (a splitmix64 finaliser over
/// the two coordinates and the axis's salt).
fn hash(x: i32, z: i32, salt: u64) -> f32 {
    let mut h = salt ^ 0x9e37_79b9_7f4a_7c15;
    for value in [x as u32 as u64, z as u32 as u64] {
        h = (h ^ value.wrapping_mul(0x1000_0000_01b3)).rotate_left(27);
        h = h.wrapping_mul(0x9e37_79b9_7f4a_7c15);
    }
    h ^= h >> 33;
    h = h.wrapping_mul(0xff51_afd7_ed55_8ccd);
    h ^= h >> 33;
    (h >> 40) as f32 / 16_777_216.0
}

/// The untaken [`nearest`] answer for a quart cell.
pub fn nearest_at(quart: [i32; 3]) -> u16 {
    nearest(&climate_at(quart))
}

/// Every lattice cell's row, built once: `noise_biome` is asked for 4,096 cells
/// of every chunk, so the exact scan runs here instead of per cell.
#[derive(Clone, Debug)]
pub struct Grid {
    cells: Vec<u8>,
}

impl Grid {
    /// Answer every lattice cell with [`nearest`].
    pub fn build() -> Self {
        let mut cells = Vec::with_capacity(LATTICE * LATTICE * LATTICE);
        for continentalness in 0..LATTICE {
            for temperature in 0..LATTICE {
                for humidity in 0..LATTICE {
                    let row = nearest(&lattice_climate(continentalness, temperature, humidity));
                    cells.push(super::table::ROWS[row as usize].biome);
                }
            }
        }
        Self { cells }
    }

    /// The biome index of a climate, by its nearest lattice cell.
    pub fn biome(&self, climate: &Climate) -> u8 {
        let continentalness = axis_step(CONTINENTALNESS, climate.continentalness);
        let temperature = axis_step(TEMPERATURE, climate.temperature);
        let humidity = axis_step(HUMIDITY, climate.humidity);
        let index = (continentalness * LATTICE + temperature) * LATTICE + humidity;
        self.cells[index]
    }

    /// The biome index at a quart cell.
    pub fn biome_at(&self, quart: [i32; 3]) -> u16 {
        u16::from(self.biome(&climate_at(quart)))
    }
}

/// Which layer of a surface a depth is: `0` is the top block, `1..=3` the
/// filler the material rule's `add_surface_depth` branch covers.
pub const FILLER_DEPTH: i32 = 3;

/// The noise settings' `sea_level`.
pub const SEA_LEVEL: i32 = 48;

/// Each slice biome's `biome_data` `height` and `variance`, in [`BIOMES`] order,
/// from the jar's `data/eternal_starlight/eternal_starlight/biome_data/`.
pub const BIOME_HEIGHT: [(i32, i32); 15] = [
    (65, 14),
    (65, 14),
    (60, 10),
    (61, 5),
    (30, 8),
    (61, 12),
    (75, 20),
    (70, 18),
    (60, 8),
    (64, 0),
    (61, 5),
    (30, 8),
    (25, 8),
    (65, 10),
    (90, 40),
];

/// One block a slice column is made of: the carried settings' `default_block`,
/// the material rule's surface layers and its later branches, and the bedrock
/// floor.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Layer {
    /// `minecraft:bedrock`, the rule's floor.
    Bedrock,
    /// `eternal_starlight:grimstone`, the noise settings' `default_block`.
    Grimstone,
    /// `eternal_starlight:nightfall_dirt`.
    NightfallDirt,
    /// `eternal_starlight:nightfall_grass_block`.
    NightfallGrass,
    /// `eternal_starlight:fantasy_grass_block`.
    FantasyGrass,
    /// `eternal_starlight:nightfall_mud`.
    NightfallMud,
    /// `eternal_starlight:packed_nightfall_mud`.
    PackedNightfallMud,
    /// `eternal_starlight:voidstone`.
    Voidstone,
    /// `eternal_starlight:twilight_sand`.
    TwilightSand,
    /// `eternal_starlight:dusted_gravel`.
    DustedGravel,
    /// `eternal_starlight:eternal_ice`.
    EternalIce,
    /// `eternal_starlight:haze_ice`.
    HazeIce,
}

impl Layer {
    /// The block id this layer places.
    pub const fn id(self) -> &'static str {
        match self {
            Self::Bedrock => "minecraft:bedrock",
            Self::Grimstone => "eternal_starlight:grimstone",
            Self::NightfallDirt => "eternal_starlight:nightfall_dirt",
            Self::NightfallGrass => "eternal_starlight:nightfall_grass_block",
            Self::FantasyGrass => "eternal_starlight:fantasy_grass_block",
            Self::NightfallMud => "eternal_starlight:nightfall_mud",
            Self::PackedNightfallMud => "eternal_starlight:packed_nightfall_mud",
            Self::Voidstone => "eternal_starlight:voidstone",
            Self::TwilightSand => "eternal_starlight:twilight_sand",
            Self::DustedGravel => "eternal_starlight:dusted_gravel",
            Self::EternalIce => "eternal_starlight:eternal_ice",
            Self::HazeIce => "eternal_starlight:haze_ice",
        }
    }

    /// This layer's place in the generator's state list, `Bedrock` first.
    pub const fn index(self) -> usize {
        match self {
            Self::Bedrock => 0,
            Self::Grimstone => 1,
            Self::NightfallDirt => 2,
            Self::NightfallGrass => 3,
            Self::FantasyGrass => 4,
            Self::NightfallMud => 5,
            Self::PackedNightfallMud => 6,
            Self::Voidstone => 7,
            Self::TwilightSand => 8,
            Self::DustedGravel => 9,
            Self::EternalIce => 10,
            Self::HazeIce => 11,
        }
    }
}

/// The block the slice's material rule puts at `depth` below the surface of
/// `biome`, or `None` where the carried rule places nothing and the noise
/// settings' `default_block` stands.
///
/// The rule is `data/eternal_starlight/worldgen/material_rule/starlight.json`:
/// the top layer under water is the biome's grass, on dry land the `water`
/// condition fails and the filler branch's depth-0 row decides. `grim_shore`
/// is excluded from the whole surface section by the rule's
/// `not biome_is(grim_shore, solaris_isles)`, so it answers `None` at every
/// depth. `warm_shore` is the rule's twilight-sand branch: it is not gated by
/// the inner water check (the jar places it inside the outer water condition
/// for the top layer and directly for the filler), so its top and filler are
/// sand on dry land and under water alike. `starlit_sea` and
/// `spiral_kelp_forest` are the rule's dusted-gravel branch: first in both
/// surface sequences, before the water check, so their top and filler are
/// gravel on dry land and under water alike. Every other carried biome,
/// `lucent_mycelium_isle` and `starlight_permafrost_forest` included, is named
/// in no surface branch and takes the default one (nightfall grass under
/// water, nightfall dirt otherwise); the permafrost forest's own branch runs
/// below these layers ([`deep_layer`]).
/// `tools/carry_content.py` proves this table against that file.
pub fn surface_layer(biome: u8, depth: i32, underwater: bool) -> Option<Layer> {
    if !(0..=FILLER_DEPTH).contains(&depth) {
        return None;
    }
    let (dry, wet, filler) = match usize::from(biome) {
        0..=2 | 4 | 6..=9 | 13..=14 => (
            Layer::NightfallDirt,
            Layer::NightfallGrass,
            Layer::NightfallDirt,
        ),
        3 => (
            Layer::NightfallMud,
            Layer::FantasyGrass,
            Layer::NightfallMud,
        ),
        10 => (
            Layer::TwilightSand,
            Layer::TwilightSand,
            Layer::TwilightSand,
        ),
        11..=12 => (
            Layer::DustedGravel,
            Layer::DustedGravel,
            Layer::DustedGravel,
        ),
        _ => return None,
    };
    Some(if depth > 0 {
        filler
    } else if underwater {
        wet
    } else {
        dry
    })
}

/// The rule's later branches for a solid block at `y`: the permafrost branch,
/// the voidstone floor and dark swamp's two mud bands. `None` leaves the
/// surface layer or the default block standing.
pub fn deep_layer(biome: u8, y: i32) -> Option<Layer> {
    if biome == 14 {
        // sequence[3]: haze ice over the absolute 0..=8 floor, eternal ice for
        // every other block. It precedes the swamp bands and the voidstone
        // branch, so for this biome it answers the whole rest of the column.
        let layer = if y <= 8 {
            Layer::HazeIce
        } else {
            Layer::EternalIce
        };
        return Some(layer);
    }
    // `vertical_gradient` from absolute 0 to 8: voidstone at and below 8.
    if y <= 8 {
        return Some(Layer::Voidstone);
    }
    if biome == 3 {
        // The rule's random bands at 22..=30 and 32..=40, at their midpoints.
        if y <= 26 {
            return Some(Layer::PackedNightfallMud);
        }
        if y <= 40 {
            return Some(Layer::NightfallMud);
        }
    }
    None
}

/// The topmost solid block of a column: the biome's `biome_data` height plus its
/// variance times a seeded value noise in -1..1.
pub fn column_height(biome: u8, x: i32, z: i32, seed: i64) -> i32 {
    let Some(&(height, variance)) = BIOME_HEIGHT.get(usize::from(biome)) else {
        return SEA_LEVEL;
    };
    let noise = seeded_noise(x, z, seed);
    height + (noise * variance as f32).round() as i32
}

/// The block of the solid part of a column at `y`, whose topmost solid block is
/// `top`: the material rule's layers in the order the jar applies them - the
/// surface section first (sequence[2]), then the permafrost branch (sequence[3]),
/// the mud bands (sequence[4]) and the voidstone floor (sequence[5]).
pub fn column_layer(biome: u8, y: i32, top: i32) -> Option<Layer> {
    if y > top {
        return None;
    }
    surface_layer(biome, top - y, top < SEA_LEVEL - 1).or_else(|| deep_layer(biome, y))
}

/// The status line `/eternal_starlight status` answers with.
pub fn status_line(
    dimension: &str,
    block: [i32; 3],
    biome: &str,
    biome_count: usize,
    surface: &str,
) -> String {
    let [x, y, z] = block;
    format!(
        "{dimension}: {biome_count} biomes; block {x} {y} {z} (cell {} {} {}) is {biome}; \
         its dry surface is {surface}",
        x >> 2,
        y >> 2,
        z >> 2
    )
}

// ---------------------------------------------------------------------------
// The ores' experience drops.
//
// The jar's ore blocks are `DropExperienceBlock`/`RedStoneOreBlock` (a
// `UniformInt` sample) or a plain `Block` (none). This pin has no experience
// declaration field (`BlockProperties`), and the engine's fallback samples by
// the block's own name (`break_experience`), which knows only vanilla ids, so a
// mod ore drops none. A block part's `exp_drop` is the pin's surface for it,
// but it gets no `RandomSource`: the sample below is a uniform draw keyed on
// the broken block and its position - the jar's range and distribution, not
// the level random's sequence (notes.md records the difference).

/// One ore block's experience drop: the block id and the `UniformInt` range
/// its class samples, both ends included (`max == min` for a plain `Block`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct OreExperience {
    /// The block id, namespaced.
    pub block: &'static str,
    /// The sample's lowest value.
    pub min: i32,
    /// The sample's highest value.
    pub max: i32,
}

impl OreExperience {
    /// One ore's range, written short enough to stay one table row per line.
    const fn new(block: &'static str, min: i32, max: i32) -> Self {
        Self { block, min, max }
    }
}

/// Every carried ore block and its experience range, from `ESBlocks.java`.
pub const ORE_EXPERIENCE: [OreExperience; 26] = [
    // DropExperienceBlock(UniformInt.of(0, 2)): the starcore family.
    OreExperience::new("eternal_starlight:grimstone_starcore_ore", 0, 2),
    OreExperience::new("eternal_starlight:voidstone_starcore_ore", 0, 2),
    OreExperience::new("eternal_starlight:eternal_ice_starcore_ore", 0, 2),
    OreExperience::new("eternal_starlight:haze_ice_starcore_ore", 0, 2),
    // DropExperienceBlock(UniformInt.of(3, 7)): the starlit diamond family.
    OreExperience::new("eternal_starlight:grimstone_starlit_diamond_ore", 3, 7),
    OreExperience::new("eternal_starlight:voidstone_starlit_diamond_ore", 3, 7),
    OreExperience::new("eternal_starlight:eternal_ice_starlit_diamond_ore", 3, 7),
    OreExperience::new("eternal_starlight:haze_ice_starlit_diamond_ore", 3, 7),
    // DropExperienceBlock(UniformInt.of(0, 2)): the malarite family.
    OreExperience::new("eternal_starlight:grimstone_malarite_ore", 0, 2),
    OreExperience::new("eternal_starlight:voidstone_malarite_ore", 0, 2),
    OreExperience::new("eternal_starlight:nightfall_mud_malarite_ore", 0, 2),
    OreExperience::new("eternal_starlight:packed_nightfall_mud_malarite_ore", 0, 2),
    // DropExperienceBlock(UniformInt.of(0, 2)): the saltpeter family.
    OreExperience::new("eternal_starlight:grimstone_saltpeter_ore", 0, 2),
    OreExperience::new("eternal_starlight:voidstone_saltpeter_ore", 0, 2),
    OreExperience::new("eternal_starlight:eternal_ice_saltpeter_ore", 0, 2),
    OreExperience::new("eternal_starlight:haze_ice_saltpeter_ore", 0, 2),
    // A plain Block: no experience.
    OreExperience::new("eternal_starlight:grimstone_deepsilver_ore", 0, 0),
    OreExperience::new("eternal_starlight:voidstone_deepsilver_ore", 0, 0),
    OreExperience::new("eternal_starlight:eternal_ice_deepsilver_ore", 0, 0),
    OreExperience::new("eternal_starlight:haze_ice_deepsilver_ore", 0, 0),
    OreExperience::new("eternal_starlight:nightfall_mud_deepsilver_ore", 0, 0),
    OreExperience::new(
        "eternal_starlight:packed_nightfall_mud_deepsilver_ore",
        0,
        0,
    ),
    // RedStoneOreBlock (vanilla's UniformInt of 1..5) on the two stone ores.
    OreExperience::new("eternal_starlight:grimstone_redstone_ore", 1, 5),
    OreExperience::new("eternal_starlight:voidstone_redstone_ore", 1, 5),
    // A plain Block: the ice redstone ores drop no experience.
    OreExperience::new("eternal_starlight:eternal_ice_redstone_ore", 0, 0),
    OreExperience::new("eternal_starlight:haze_ice_redstone_ore", 0, 0),
];

/// The experience range of `block`, if it is a carried ore.
pub fn ore_experience(block: &str) -> Option<(i32, i32)> {
    ORE_EXPERIENCE
        .iter()
        .find(|ore| ore.block == block)
        .map(|ore| (ore.min, ore.max))
}

/// splitmix64's finalizer: a bijective avalanche over the whole word.
fn mix(mut z: u64) -> u64 {
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

/// A uniform draw in `min..=max` from a stream keyed on `block` and `pos`.
///
/// The pin's `BlockPart::exp_drop` gets no `RandomSource`, so the draw cannot
/// advance the level's own sequence the way the jar's `UniformInt` sample does;
/// it is a hash of the broken block and its position instead - the same range
/// and a uniform distribution, deterministic per position.
pub fn experience_draw(min: i32, max: i32, block: &str, pos: [i32; 3]) -> i32 {
    if max <= min {
        return min;
    }
    let mut seed = 0x9e37_79b9_7f4a_7c15_u64;
    for value in pos {
        seed = mix(seed ^ u64::from(value.cast_unsigned()));
    }
    for byte in block.bytes() {
        seed = mix(seed ^ u64::from(byte));
    }
    let width = u64::from((max - min).cast_unsigned()) + 1;
    min + (seed % width) as i32
}

// ---------------------------------------------------------------------------
// starcore_block's lava absorb.
//
// The jar's `StarcoreBlock` (StarcoreBlock.java at the upstream clone
// e5e69cc) overrides `onPlace`/`neighborChanged` with one search: vanilla's
// `BlockPos.breadthFirstTraversal(pos, 6, 65, neighbourProvider, nodeProcessor)`
// from the block's own position. In 1.21.1 the traversal visits a position
// once; a position the predicate accepts is counted and, while its depth is
// below the maximum, expanded; a refused one is skipped - neither counted nor
// expanded. The predicate answers true for the starcore position itself and
// for every position whose fluid is lava, draining that lava as it does, so
// the count is 1 + the lava cells found and the block becomes
// `blazing_starcore_block` when it is more than 1.
//
// This is the pure half: [`lava_absorb`] runs the traversal over a probe and
// returns the lava cells it accepted, in visit order; the glue drains them and
// swaps the block.

/// The deepest a lava cell may sit from the block, in block steps: the jar's
/// `maxDepth` (6).
pub const ABSORB_MAX_DEPTH: i32 = 6;
/// How many positions one search accepts, the block itself included: the
/// jar's `maxCount` (65), so at most 64 lava cells are drained.
pub const ABSORB_MAX_COUNT: u32 = 65;

/// `Direction.values()` order the traversal asks neighbours in (1.21.1:
/// DOWN, UP, NORTH, SOUTH, WEST, EAST).
pub const DIRECTIONS: [[i32; 3]; 6] = [
    [0, -1, 0],
    [0, 1, 0],
    [0, 0, -1],
    [0, 0, 1],
    [-1, 0, 0],
    [1, 0, 0],
];

/// One cell's answer for [`lava_absorb`].
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LavaCell {
    /// The cell holds lava.
    Lava,
    /// The cell holds anything else: air, water, a solid block.
    Other,
}

/// What one absorb search found.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LavaAbsorb {
    /// Every accepted lava cell, in visit order (the order the jar drains
    /// them in).
    pub lava: Vec<[i32; 3]>,
    /// Whether at least one lava cell was found: the traversal's count is more
    /// than the start's 1, which is when the jar swaps the block.
    pub convert: bool,
}

/// The lava cells a starcore block at `start` absorbs, and whether it converts.
///
/// Vanilla's `BlockPos.breadthFirstTraversal(start, 6, 65, …)`: a position is
/// visited once; an accepted position (`start`, or a [`LavaCell::Lava`]) is
/// counted and, below the depth limit, expanded; a refused one is skipped.
/// Counting stops at [`ABSORB_MAX_COUNT`].
pub fn lava_absorb(start: [i32; 3], mut cell: impl FnMut([i32; 3]) -> LavaCell) -> LavaAbsorb {
    let mut found = LavaAbsorb::default();
    let mut queue = std::collections::VecDeque::from([(start, 0)]);
    let mut visited = std::collections::HashSet::new();
    let mut count = 0u32;
    while let Some((pos, depth)) = queue.pop_front() {
        if !visited.insert(pos) {
            continue;
        }
        let accepted = pos == start || cell(pos) == LavaCell::Lava;
        if !accepted {
            continue;
        }
        count += 1;
        if pos != start {
            found.lava.push(pos);
        }
        if count >= ABSORB_MAX_COUNT {
            break;
        }
        if depth < ABSORB_MAX_DEPTH {
            for step in DIRECTIONS {
                queue.push_back((
                    [pos[0] + step[0], pos[1] + step[1], pos[2] + step[2]],
                    depth + 1,
                ));
            }
        }
    }
    found.convert = count > 1;
    found
}

/// Whether `BlazingStarcoreBlock` reverts to `starcore_block`: the jar's
/// `isAffectedByFluid` asks the six face-adjacent fluid states plus the block's
/// own state's fluid (`BlazingStarcoreBlock.java:49-51`).
pub fn blazing_water_revert(
    pos: [i32; 3],
    mut fluid: impl FnMut([i32; 3]) -> bool,
    own_water: bool,
) -> bool {
    own_water
        || DIRECTIONS
            .iter()
            .any(|step| fluid([pos[0] + step[0], pos[1] + step[1], pos[2] + step[2]]))
}

#[cfg(test)]
mod tests {
    use super::super::table::{BIOMES, INTERVALS, ROWS};
    use super::*;

    fn interval(axis: usize, row: &Row) -> (f32, f32) {
        INTERVALS[axis][row.axes[axis] as usize]
    }

    #[test]
    fn a_value_inside_an_interval_is_at_no_distance() {
        assert_eq!(axis_distance((-0.5, 0.5), 0.0), 0.0);
        assert_eq!(axis_distance((-0.5, 0.5), -0.5), 0.0);
        assert_eq!(axis_distance((0.0, 0.0), 0.0), 0.0);
    }

    #[test]
    fn a_value_outside_an_interval_is_as_far_outside_as_it_is() {
        assert_eq!(axis_distance((-0.5, 0.5), -0.75), 0.25);
        assert_eq!(axis_distance((-0.5, 0.5), 1.0), 0.5);
        assert_eq!(axis_distance((0.2, 0.4), 1.0), 0.6);
    }

    #[test]
    fn the_distance_is_the_sum_of_the_axes_plus_the_offset() {
        let row = Row {
            biome: 0,
            axes: [0; AXES],
            offset: 0.0,
        };
        let mut climate = Climate {
            temperature: 0.0,
            humidity: 0.0,
            continentalness: 0.0,
            erosion: 0.0,
            depth: 0.0,
            weirdness: 0.0,
        };
        // Every interval of the first row is the first interval of its axis;
        // pick a climate far outside all of them so the sum is visible.
        let expected: f32 = (0..AXES)
            .map(|axis| axis_distance(interval(axis, &row), -2.0))
            .sum();
        climate.temperature = -2.0;
        climate.humidity = -2.0;
        climate.continentalness = -2.0;
        climate.erosion = -2.0;
        climate.depth = -2.0;
        climate.weirdness = -2.0;
        assert_eq!(distance(&row, &climate), expected);
        let offset = Row {
            offset: 0.25,
            ..row
        };
        assert_eq!(distance(&offset, &climate), expected + 0.25);
    }

    #[test]
    fn the_table_is_the_jar_rows_for_the_fifteen_slice_biomes() {
        assert_eq!(ROWS.len(), 9349);
        assert_eq!(BIOMES.len(), 15);
        let mut counts = [0usize; 15];
        for row in ROWS.iter() {
            counts[usize::from(row.biome)] += 1;
            for axis in 0..AXES {
                let (min, max) = interval(axis, row);
                assert!(min <= max, "{min} > {max}");
                assert!((-2.0..=2.0).contains(&min), "{min} out of range");
                assert!((-2.0..=2.0).contains(&max), "{max} out of range");
            }
        }
        assert_eq!(
            counts,
            [
                1350, 486, 1242, 1806, 3, 24, 933, 1206, 702, 4, 660, 12, 9, 3, 909
            ]
        );
    }

    #[test]
    fn the_biome_ids_are_the_slice() {
        assert_eq!(
            BIOMES,
            [
                "eternal_starlight:starlight_forest",
                "eternal_starlight:starlight_dense_forest",
                "eternal_starlight:glimmer_scrubland",
                "eternal_starlight:dark_swamp",
                "eternal_starlight:icy_sea",
                "eternal_starlight:grim_shore",
                "eternal_starlight:starlight_taiga",
                "eternal_starlight:scarlet_forest",
                "eternal_starlight:umbral_plains",
                "eternal_starlight:starlit_sky",
                "eternal_starlight:warm_shore",
                "eternal_starlight:starlit_sea",
                "eternal_starlight:spiral_kelp_forest",
                "eternal_starlight:lucent_mycelium_isle",
                "eternal_starlight:starlight_permafrost_forest",
            ]
        );
    }

    /// The sixth biome: the rule's `not biome_is(grim_shore, solaris_isles)`
    /// excludes it from the whole surface section, so its column is the
    /// default block (grimstone) down to the voidstone floor; its own
    /// `biome_data` row is height 61, variance 12.
    #[test]
    fn a_grim_shore_column_has_no_surface_layer() {
        assert_eq!(BIOME_HEIGHT.len(), BIOMES.len());
        assert_eq!(BIOME_HEIGHT[5], (61, 12));
        for depth in 0..=FILLER_DEPTH {
            assert_eq!(surface_layer(5, depth, false), None);
            assert_eq!(surface_layer(5, depth, true), None);
        }
        assert_eq!(deep_layer(5, 8), Some(Layer::Voidstone));
        for cell in [[0, 0], [37, -19], [-500, 900]] {
            let top = column_height(5, cell[0], cell[1], 20261105);
            assert!(
                (49..=73).contains(&top),
                "grim shore top {top} outside 61±12"
            );
        }
    }

    /// The seventh biome: the material rule names it in no branch, so it hits
    /// the default one - nightfall grass under water, nightfall dirt on dry
    /// land and for the filler - over its own `biome_data` row, height 75 and
    /// variance 20.
    #[test]
    fn a_starlight_taiga_column_is_the_default_branch_over_its_height_row() {
        assert_eq!(BIOME_HEIGHT.len(), BIOMES.len());
        assert_eq!(BIOME_HEIGHT[6], (75, 20));
        assert_eq!(surface_layer(6, 0, true), Some(Layer::NightfallGrass));
        assert_eq!(surface_layer(6, 0, false), Some(Layer::NightfallDirt));
        assert_eq!(
            surface_layer(6, FILLER_DEPTH, false),
            Some(Layer::NightfallDirt)
        );
        for cell in [[0, 0], [37, -19], [-500, 900]] {
            let top = column_height(6, cell[0], cell[1], 20261105);
            assert!((55..=95).contains(&top), "taiga top {top} outside 75±20");
        }
    }

    /// The eighth biome: the material rule names it in no branch, so it hits
    /// the default one - nightfall grass under water, nightfall dirt on dry
    /// land and for the filler - over its own `biome_data` row, height 70 and
    /// variance 18.
    #[test]
    fn a_scarlet_forest_column_is_the_default_branch_over_its_height_row() {
        assert_eq!(BIOME_HEIGHT.len(), BIOMES.len());
        assert_eq!(BIOME_HEIGHT[7], (70, 18));
        assert_eq!(surface_layer(7, 0, true), Some(Layer::NightfallGrass));
        assert_eq!(surface_layer(7, 0, false), Some(Layer::NightfallDirt));
        assert_eq!(
            surface_layer(7, FILLER_DEPTH, false),
            Some(Layer::NightfallDirt)
        );
        for cell in [[0, 0], [37, -19], [-500, 900]] {
            let top = column_height(7, cell[0], cell[1], 20261105);
            assert!(
                (52..=88).contains(&top),
                "scarlet forest top {top} outside 70±18"
            );
        }
    }

    /// The ninth biome: the material rule names it in no branch, so it hits
    /// the default one - nightfall grass under water, nightfall dirt on dry
    /// land and for the filler - over its own `biome_data` row, height 60 and
    /// variance 8.
    #[test]
    fn an_umbral_plains_column_is_the_default_branch_over_its_height_row() {
        assert_eq!(BIOME_HEIGHT.len(), BIOMES.len());
        assert_eq!(BIOME_HEIGHT[8], (60, 8));
        assert_eq!(surface_layer(8, 0, true), Some(Layer::NightfallGrass));
        assert_eq!(surface_layer(8, 0, false), Some(Layer::NightfallDirt));
        assert_eq!(
            surface_layer(8, FILLER_DEPTH, false),
            Some(Layer::NightfallDirt)
        );
        for cell in [[0, 0], [37, -19], [-500, 900]] {
            let top = column_height(8, cell[0], cell[1], 20261105);
            assert!(
                (52..=68).contains(&top),
                "umbral plains top {top} outside 60±8"
            );
        }
    }

    /// The tenth biome: the material rule names it in no branch, so it hits
    /// the default one - nightfall grass under water, nightfall dirt on dry
    /// land and for the filler - over its own `biome_data` row, height 64 and
    /// variance 0 (so its column height is exactly 64).
    #[test]
    fn a_starlit_sky_column_is_the_default_branch_over_its_height_row() {
        assert_eq!(BIOME_HEIGHT.len(), BIOMES.len());
        assert_eq!(BIOME_HEIGHT[9], (64, 0));
        assert_eq!(surface_layer(9, 0, true), Some(Layer::NightfallGrass));
        assert_eq!(surface_layer(9, 0, false), Some(Layer::NightfallDirt));
        assert_eq!(
            surface_layer(9, FILLER_DEPTH, false),
            Some(Layer::NightfallDirt)
        );
        for cell in [[0, 0], [37, -19], [-500, 900]] {
            assert_eq!(
                column_height(9, cell[0], cell[1], 20261105),
                64,
                "starlit sky has variance 0: its top is its height at every cell"
            );
        }
    }

    /// The eleventh biome: the material rule's twilight-sand branch names it
    /// (inside the surface section's water condition for the top layer, and
    /// directly for the filler), so its column top is twilight sand over its
    /// own `biome_data` row, height 61 and variance 5.
    #[test]
    fn a_warm_shore_column_is_twilight_sand_over_its_height_row() {
        assert_eq!(BIOME_HEIGHT.len(), BIOMES.len());
        assert_eq!(BIOME_HEIGHT[10], (61, 5));
        // The twilight-sand condition is not gated by the inner water check:
        // the top layer is sand on dry land and under water alike.
        assert_eq!(surface_layer(10, 0, false), Some(Layer::TwilightSand));
        assert_eq!(surface_layer(10, 0, true), Some(Layer::TwilightSand));
        assert_eq!(
            surface_layer(10, FILLER_DEPTH, false),
            Some(Layer::TwilightSand)
        );
        for cell in [[0, 0], [37, -19], [-500, 900]] {
            let top = column_height(10, cell[0], cell[1], 20261105);
            assert!(
                (56..=66).contains(&top),
                "warm shore top {top} outside 61±5"
            );
        }
    }

    /// The twelfth biome: the material rule's dusted-gravel condition names it
    /// first in both surface sequences (top and filler, before the water
    /// check), so its column is dusted gravel over its own `biome_data` row,
    /// height 30 and variance 8.
    #[test]
    fn a_starlit_sea_column_is_dusted_gravel_over_its_height_row() {
        assert_eq!(BIOME_HEIGHT.len(), BIOMES.len());
        assert_eq!(BIOME_HEIGHT[11], (30, 8));
        // The dusted-gravel condition is not gated by the water check: the
        // top layer is gravel on dry land and under water alike.
        assert_eq!(surface_layer(11, 0, false), Some(Layer::DustedGravel));
        assert_eq!(surface_layer(11, 0, true), Some(Layer::DustedGravel));
        assert_eq!(
            surface_layer(11, FILLER_DEPTH, false),
            Some(Layer::DustedGravel)
        );
        for cell in [[0, 0], [37, -19], [-500, 900]] {
            let top = column_height(11, cell[0], cell[1], 20261105);
            assert!(
                (22..=38).contains(&top),
                "starlit sea top {top} outside 30±8"
            );
        }
    }

    /// The thirteenth biome: the material rule's dusted-gravel condition names
    /// it beside starlit_sea (first in both surface sequences, before the
    /// water check), so its column is dusted gravel over its own `biome_data`
    /// row, height 25 and variance 8.
    #[test]
    fn a_spiral_kelp_forest_column_is_dusted_gravel_over_its_height_row() {
        assert_eq!(BIOME_HEIGHT.len(), BIOMES.len());
        assert_eq!(BIOME_HEIGHT[12], (25, 8));
        // The dusted-gravel condition is not gated by the water check: the
        // top layer is gravel on dry land and under water alike.
        assert_eq!(surface_layer(12, 0, false), Some(Layer::DustedGravel));
        assert_eq!(surface_layer(12, 0, true), Some(Layer::DustedGravel));
        assert_eq!(
            surface_layer(12, FILLER_DEPTH, false),
            Some(Layer::DustedGravel)
        );
        for cell in [[0, 0], [37, -19], [-500, 900]] {
            let top = column_height(12, cell[0], cell[1], 20261105);
            assert!(
                (17..=33).contains(&top),
                "spiral kelp forest top {top} outside 25±8"
            );
        }
    }

    /// The fourteenth biome: the material rule names it in no branch (0
    /// mentions), so it hits the default one - nightfall grass under water,
    /// nightfall dirt on dry land and for the filler - over its own
    /// `biome_data` row, height 65 and variance 10.
    #[test]
    fn a_lucent_mycelium_isle_column_is_the_default_branch_over_its_height_row() {
        assert_eq!(BIOME_HEIGHT.len(), BIOMES.len());
        assert_eq!(BIOME_HEIGHT[13], (65, 10));
        assert_eq!(surface_layer(13, 0, true), Some(Layer::NightfallGrass));
        assert_eq!(surface_layer(13, 0, false), Some(Layer::NightfallDirt));
        assert_eq!(
            surface_layer(13, FILLER_DEPTH, false),
            Some(Layer::NightfallDirt)
        );
        for cell in [[0, 0], [37, -19], [-500, 900]] {
            let top = column_height(13, cell[0], cell[1], 20261105);
            assert!(
                (55..=75).contains(&top),
                "lucent mycelium isle top {top} outside 65±10"
            );
        }
    }

    /// The fifteenth biome: the material rule's permafrost branch (`sequence[3]`
    /// in the jar's rule) names it, so its column is the default branch on the
    /// top layers, then the branch's eternal ice below them and its haze ice
    /// over the absolute 0..=8 floor, over its own `biome_data` row, height 90
    /// and variance 40.
    #[test]
    fn a_starlight_permafrost_forest_column_is_eternal_ice_under_the_default_branch() {
        assert_eq!(BIOME_HEIGHT.len(), BIOMES.len());
        assert_eq!(BIOME_HEIGHT[14], (90, 40));
        assert_eq!(surface_layer(14, 0, true), Some(Layer::NightfallGrass));
        assert_eq!(surface_layer(14, 0, false), Some(Layer::NightfallDirt));
        assert_eq!(
            surface_layer(14, FILLER_DEPTH, false),
            Some(Layer::NightfallDirt)
        );
        // The branch's own blocks: haze ice at the absolute 0..=8 floor,
        // eternal ice for every solid block the surface section did not take.
        assert_eq!(deep_layer(14, 8), Some(Layer::HazeIce));
        assert_eq!(deep_layer(14, 9), Some(Layer::EternalIce));
        assert_eq!(deep_layer(14, 200), Some(Layer::EternalIce));
        let top = 100;
        assert_eq!(column_layer(14, top, top), Some(Layer::NightfallDirt));
        assert_eq!(column_layer(14, top - 4, top), Some(Layer::EternalIce));
        assert_eq!(column_layer(14, 4, top), Some(Layer::HazeIce));
        for cell in [[0, 0], [37, -19], [-500, 900]] {
            let top = column_height(14, cell[0], cell[1], 20261105);
            assert!(
                (50..=130).contains(&top),
                "permafrost forest top {top} outside 90±40"
            );
        }
    }

    /// The fifth biome: a sea floor below sea level, so the material rule's
    /// water condition selects its wet branch, and its own `biome_data` row
    /// (height 30, variance 8) is what the column uses.
    #[test]
    fn an_icy_sea_top_is_wet_grass_over_its_own_height_row() {
        assert_eq!(BIOME_HEIGHT.len(), BIOMES.len());
        assert_eq!(BIOME_HEIGHT[4], (30, 8));
        assert_eq!(surface_layer(4, 0, true), Some(Layer::NightfallGrass));
        assert_eq!(surface_layer(4, 0, false), Some(Layer::NightfallDirt));
        assert_eq!(
            surface_layer(4, FILLER_DEPTH, true),
            Some(Layer::NightfallDirt)
        );
        for cell in [[0, 0], [37, -19], [-500, 900]] {
            let top = column_height(4, cell[0], cell[1], 20261105);
            assert!((22..=38).contains(&top), "icy sea top {top} outside 30±8");
        }
    }

    /// The origin quart cell answers the starlit sea through the lattice grid
    /// the game uses (`Grid::biome` quantises the climate before the lookup);
    /// the e2e asserts this exact position, so a table change that moves it
    /// must be seen here first. History: the starlit_sky slice widened
    /// CONTINENTALNESS to -1.2 (the union of the carried biomes' ranges), which
    /// moved the origin from the starlight taiga to the icy sea; the starlit_sea
    /// slice's 12 rows then took it over from the icy sea (measured: starlit_sea
    /// wins 1,712 of 4,096 lattice cells, agreement with the jar's full table
    /// 37.3 % -> 57.6 %). The spiral_kelp_forest slice's 9 rows leave it at the
    /// starlit sea (agreement 57.6 % -> 65.4 %; the spiral wins 448 cells, none
    /// of them the origin), recorded in notes.md. The spiral kelp forest is
    /// proved in the e2e at a probed cell.
    #[test]
    fn the_origin_cell_is_the_starlit_sea() {
        let answer = shared_grid().biome(&climate_at([0, 17, 0]));
        assert_eq!(BIOMES[usize::from(answer)], "eternal_starlight:starlit_sea");
    }

    #[test]
    fn nearest_answers_the_row_whose_intervals_contain_the_climate() {
        // The first row's own interval centre is inside it, so the scan cannot
        // do better than 0 and the first such row wins.
        let row = ROWS[0];
        let climate = Climate {
            temperature: midpoint(interval(0, &row)),
            humidity: midpoint(interval(1, &row)),
            continentalness: midpoint(interval(2, &row)),
            erosion: midpoint(interval(3, &row)),
            depth: midpoint(interval(4, &row)),
            weirdness: midpoint(interval(5, &row)),
        };
        let answer = nearest(&climate);
        assert_eq!(distance(&ROWS[answer as usize], &climate), 0.0);
        assert_eq!(answer, 0);
    }

    #[test]
    fn nearest_is_the_smallest_distance_in_the_table() {
        for cell in [[0, 0, 0], [13, 7, 91], [-40, 3, 22], [256, 0, -256]] {
            let climate = climate_at(cell);
            let answer = nearest(&climate);
            let best = distance(&ROWS[answer as usize], &climate);
            for row in ROWS.iter() {
                assert!(
                    distance(row, &climate) >= best,
                    "{cell:?}: {row:?} beats the answer"
                );
            }
        }
    }

    fn midpoint((min, max): (f32, f32)) -> f32 {
        (min + max) / 2.0
    }

    /// One grid for every test: building it is the port's startup cost, and it
    /// is 8,440 rows times 4,096 cells.
    fn shared_grid() -> &'static Grid {
        static GRID: std::sync::OnceLock<Grid> = std::sync::OnceLock::new();
        GRID.get_or_init(Grid::build)
    }

    #[test]
    fn a_lattice_cell_sits_inside_its_axis_range() {
        for step in 0..LATTICE {
            let climate = lattice_climate(step, LATTICE - 1 - step, step);
            assert!((CONTINENTALNESS.0..=CONTINENTALNESS.1).contains(&climate.continentalness));
            assert!((TEMPERATURE.0..=TEMPERATURE.1).contains(&climate.temperature));
            assert!((HUMIDITY.0..=HUMIDITY.1).contains(&climate.humidity));
            assert_eq!(climate.erosion, 0.0);
            assert_eq!(climate.depth, 0.0);
            assert_eq!(climate.weirdness, 0.0);
        }
        assert_eq!(lattice_climate(0, 0, 0).continentalness, CONTINENTALNESS.0);
        assert_eq!(
            lattice_climate(LATTICE - 1, LATTICE - 1, LATTICE - 1).continentalness,
            CONTINENTALNESS.1
        );
    }

    #[test]
    fn a_quart_cell_always_gives_the_same_climate() {
        let cell = [17, -3, 42];
        assert_eq!(climate_at(cell), climate_at(cell));
        assert_ne!(climate_at([0, 0, 0]), climate_at([64, 0, 64]));
    }

    #[test]
    fn the_grid_answers_the_nearest_row_of_its_lattice_cell() {
        let grid = shared_grid();
        for continentalness in [0, 5, LATTICE - 1] {
            for temperature in [0, 9, LATTICE - 1] {
                for humidity in [0, 3, LATTICE - 1] {
                    let climate = lattice_climate(continentalness, temperature, humidity);
                    assert_eq!(
                        grid.biome(&climate),
                        ROWS[nearest(&climate) as usize].biome,
                        "cell {continentalness},{temperature},{humidity}"
                    );
                }
            }
        }
    }

    #[test]
    fn the_grid_covers_every_slice_biome() {
        let grid = shared_grid();
        let mut seen = [false; 15];
        for continentalness in 0..LATTICE {
            for temperature in 0..LATTICE {
                for humidity in 0..LATTICE {
                    let climate = lattice_climate(continentalness, temperature, humidity);
                    seen[usize::from(grid.biome(&climate))] = true;
                }
            }
        }
        assert_eq!(seen, [true; 15], "a slice biome is never selected");
    }

    #[test]
    fn the_grid_is_a_pure_function_of_the_cell() {
        let grid = shared_grid();
        for cell in [[0, 0, 0], [7, 60, -7], [-129, -8, 300]] {
            assert_eq!(
                grid.biome_at(cell),
                grid.biome_at(cell),
                "the grid changed between two reads at {cell:?}"
            );
            assert_eq!(
                u16::from(
                    ROWS[nearest(&lattice_climate(
                        axis_step(CONTINENTALNESS, climate_at(cell).continentalness),
                        axis_step(TEMPERATURE, climate_at(cell).temperature),
                        axis_step(HUMIDITY, climate_at(cell).humidity),
                    )) as usize]
                        .biome
                ),
                grid.biome_at(cell),
                "the exact scan and the grid disagree at {cell:?}"
            );
        }
    }

    #[test]
    fn a_dry_top_is_the_biomes_own_surface_and_its_filler_follows() {
        // starlight_forest (0) and dark_swamp (3): the rule's two branches.
        assert_eq!(surface_layer(0, 0, false), Some(Layer::NightfallDirt));
        assert_eq!(surface_layer(0, 0, true), Some(Layer::NightfallGrass));
        assert_eq!(
            surface_layer(0, FILLER_DEPTH, false),
            Some(Layer::NightfallDirt)
        );
        assert_eq!(surface_layer(3, 0, false), Some(Layer::NightfallMud));
        assert_eq!(surface_layer(3, 0, true), Some(Layer::FantasyGrass));
        assert_eq!(
            surface_layer(3, FILLER_DEPTH, true),
            Some(Layer::NightfallMud)
        );
        // Below the filler the rule places nothing and grimstone (the noise
        // settings' default block) stands.
        assert_eq!(surface_layer(0, FILLER_DEPTH + 1, false), None);
        // The last carried biome is on the default branch; a biome the slice
        // does not carry is outside every branch.
        assert_eq!(surface_layer(14, 0, false), Some(Layer::NightfallDirt));
        assert_eq!(surface_layer(15, 0, false), None);
    }

    #[test]
    fn the_deep_branches_are_the_voidstone_floor_and_the_swamp_bands() {
        // The voidstone branch is `absolute` 0 to 8, over every biome.
        assert_eq!(deep_layer(0, 8), Some(Layer::Voidstone));
        assert_eq!(deep_layer(0, 9), None);
        assert_eq!(deep_layer(3, -64), Some(Layer::Voidstone));
        // dark_swamp's bands: packed mud in 22..=30, mud in 32..=40, the rule's
        // random transitions at their midpoints.
        assert_eq!(deep_layer(3, 40), Some(Layer::NightfallMud));
        assert_eq!(deep_layer(3, 26), Some(Layer::PackedNightfallMud));
        assert_eq!(deep_layer(3, 41), None);
        assert_eq!(deep_layer(0, 40), None);
    }

    #[test]
    fn a_column_is_grimstone_under_its_layers_and_voidstone_at_the_floor() {
        let top = 70;
        assert_eq!(column_layer(0, top, top), Some(Layer::NightfallDirt));
        assert_eq!(column_layer(0, top - 1, top), Some(Layer::NightfallDirt));
        assert_eq!(column_layer(0, top - 4, top), None);
        assert_eq!(column_layer(0, 8, top), Some(Layer::Voidstone));
        assert_eq!(column_layer(3, 35, top), Some(Layer::NightfallMud));
        assert_eq!(column_layer(3, 25, top), Some(Layer::PackedNightfallMud));
        assert_eq!(column_layer(0, top + 1, top), None);
    }

    #[test]
    fn a_columns_height_is_its_biomes_height_within_its_variance() {
        assert_eq!(BIOME_HEIGHT.len(), BIOMES.len());
        for (biome, (height, variance)) in BIOME_HEIGHT.iter().enumerate() {
            for cell in [[0, 0], [37, -19], [-500, 900]] {
                let actual = column_height(biome as u8, cell[0], cell[1], 20261105);
                assert!(
                    (height - variance..=height + variance).contains(&actual),
                    "biome {biome} at {cell:?}: {actual} outside {height}±{variance}"
                );
            }
        }
        // A different seed moves the noise, not the range.
        let a = column_height(0, 11, 13, 1);
        let b = column_height(0, 11, 13, 2);
        assert!((41..=79).contains(&a) && (41..=79).contains(&b));
    }

    #[test]
    fn a_columns_height_is_the_same_for_the_same_seed_and_position() {
        assert_eq!(
            column_height(3, 100, -100, 7),
            column_height(3, 100, -100, 7)
        );
    }

    #[test]
    fn every_layer_has_its_own_id_and_its_own_state_slot() {
        let layers = [
            Layer::Bedrock,
            Layer::Grimstone,
            Layer::NightfallDirt,
            Layer::NightfallGrass,
            Layer::FantasyGrass,
            Layer::NightfallMud,
            Layer::PackedNightfallMud,
            Layer::Voidstone,
            Layer::TwilightSand,
            Layer::DustedGravel,
            Layer::EternalIce,
            Layer::HazeIce,
        ];
        for (slot, layer) in layers.iter().enumerate() {
            assert_eq!(layer.index(), slot);
            assert!(!layer.id().is_empty());
        }
        for (a, first) in layers.iter().enumerate() {
            for second in &layers[a + 1..] {
                assert_ne!(first.id(), second.id());
            }
        }
    }

    #[test]
    fn the_status_line_names_the_dimension_biome_count_and_answer() {
        assert_eq!(
            status_line(
                "eternal_starlight:starlight",
                [10, 70, -4],
                "eternal_starlight:dark_swamp",
                4,
                "eternal_starlight:nightfall_mud",
            ),
            "eternal_starlight:starlight: 4 biomes; block 10 70 -4 (cell 2 17 -1) is \
             eternal_starlight:dark_swamp; its dry surface is eternal_starlight:nightfall_mud"
        );
    }

    /// The experience each carried ore samples, read from `ESBlocks.java`
    /// (the DropExperienceBlock/RedStoneOreBlock UniformInt; a plain Block is
    /// 0). Written out here as the jar's census, not read from the table.
    #[test]
    fn every_carried_ore_samples_the_jars_experience_range() {
        let expected = [
            ("grimstone_starcore_ore", 0, 2),
            ("voidstone_starcore_ore", 0, 2),
            ("eternal_ice_starcore_ore", 0, 2),
            ("haze_ice_starcore_ore", 0, 2),
            ("grimstone_starlit_diamond_ore", 3, 7),
            ("voidstone_starlit_diamond_ore", 3, 7),
            ("eternal_ice_starlit_diamond_ore", 3, 7),
            ("haze_ice_starlit_diamond_ore", 3, 7),
            ("grimstone_malarite_ore", 0, 2),
            ("voidstone_malarite_ore", 0, 2),
            ("nightfall_mud_malarite_ore", 0, 2),
            ("packed_nightfall_mud_malarite_ore", 0, 2),
            ("grimstone_saltpeter_ore", 0, 2),
            ("voidstone_saltpeter_ore", 0, 2),
            ("eternal_ice_saltpeter_ore", 0, 2),
            ("haze_ice_saltpeter_ore", 0, 2),
            ("grimstone_deepsilver_ore", 0, 0),
            ("voidstone_deepsilver_ore", 0, 0),
            ("eternal_ice_deepsilver_ore", 0, 0),
            ("haze_ice_deepsilver_ore", 0, 0),
            ("nightfall_mud_deepsilver_ore", 0, 0),
            ("packed_nightfall_mud_deepsilver_ore", 0, 0),
            ("grimstone_redstone_ore", 1, 5),
            ("voidstone_redstone_ore", 1, 5),
            ("eternal_ice_redstone_ore", 0, 0),
            ("haze_ice_redstone_ore", 0, 0),
        ];
        assert_eq!(
            ORE_EXPERIENCE.len(),
            expected.len(),
            "the table is not the carried ore set"
        );
        for (block, min, max) in expected {
            let id = format!("eternal_starlight:{block}");
            assert_eq!(
                ore_experience(&id),
                Some((min, max)),
                "{block} does not sample the jar's experience"
            );
        }
        assert_eq!(ore_experience("minecraft:stone"), None);
    }

    /// The draw covers the jar's whole range, uniformly enough to see every
    /// value, and repeats for the same input.
    #[test]
    fn an_experience_draw_is_the_jars_uniform_range() {
        let block = "eternal_starlight:grimstone_starlit_diamond_ore";
        for (min, max) in [(0, 2), (3, 7), (1, 5), (0, 0)] {
            let width = usize::try_from(max - min + 1).expect("a small range");
            let mut seen = vec![0usize; width];
            for x in 0..64 {
                for z in 0..64 {
                    let value = experience_draw(min, max, block, [x, 64, z]);
                    assert!(
                        (min..=max).contains(&value),
                        "the draw {value} is outside {min}..={max}"
                    );
                    seen[usize::try_from(value - min).expect("in range")] += 1;
                }
            }
            if max > min {
                for (offset, count) in seen.iter().enumerate() {
                    assert!(
                        *count > 0,
                        "the value {} never appeared over 4096 draws",
                        min + i32::try_from(offset).expect("a small offset")
                    );
                }
            }
        }
        assert_eq!(
            experience_draw(3, 7, block, [1, 2, 3]),
            experience_draw(3, 7, block, [1, 2, 3]),
            "the draw is not deterministic"
        );
    }

    /// StarcoreBlock's search: the block itself is accepted (the traversal's
    /// count starts at 1) and expands, a connected lava cell is accepted and
    /// expands, and a cell of anything else is skipped - so lava behind air is
    /// never reached.
    #[test]
    fn a_starcore_absorbs_only_lava_connected_to_it() {
        let lava = [[0, 0, 1], [0, 1, 1], [0, 0, 3]];
        let plan = lava_absorb([0, 0, 0], |pos| {
            if lava.contains(&pos) {
                LavaCell::Lava
            } else {
                LavaCell::Other
            }
        });
        assert_eq!(plan.lava, [[0, 0, 1], [0, 1, 1]]);
        assert!(plan.convert);
    }

    /// No lava near: the traversal counts only the block itself, so nothing is
    /// drained and the block stays starcore_block (the jar's `> 1`).
    #[test]
    fn a_starcore_with_no_lava_stays_starcore() {
        let plan = lava_absorb([5, 5, 5], |_| LavaCell::Other);
        assert!(plan.lava.is_empty());
        assert!(!plan.convert);
    }

    /// A lava line reaches six blocks (maxDepth 6 expands depth < 6), not seven.
    #[test]
    fn the_absorb_reaches_six_blocks_deep() {
        let plan = lava_absorb([0, 0, 0], |pos| {
            if pos[0] == 0 && pos[2] == 0 && (1..=7).contains(&pos[1]) {
                LavaCell::Lava
            } else {
                LavaCell::Other
            }
        });
        assert_eq!(plan.lava, (1..=6).map(|y| [0, y, 0]).collect::<Vec<_>>());
        assert!(plan.convert);
    }

    /// The traversal accepts 65 positions including the start, so a large lava
    /// pool is drained 64 cells at most (the jar's maxCount).
    #[test]
    fn the_absorb_drains_at_most_sixty_four_lava_cells() {
        let plan = lava_absorb([0, 0, 0], |pos| {
            if pos.iter().all(|v| (-2..=2).contains(v)) {
                LavaCell::Lava
            } else {
                LavaCell::Other
            }
        });
        assert_eq!(plan.lava.len(), 64);
        assert!(plan.convert);
    }

    /// Neighbours are asked in `Direction.values()` order: DOWN before UP.
    #[test]
    fn the_absorb_visits_down_before_up() {
        let plan = lava_absorb([0, 0, 0], |pos| {
            if pos == [0, -1, 0] || pos == [0, 1, 0] {
                LavaCell::Lava
            } else {
                LavaCell::Other
            }
        });
        assert_eq!(plan.lava, [[0, -1, 0], [0, 1, 0]]);
    }

    /// The block's own cell is the traversal's start, never a probed lava cell.
    #[test]
    fn the_search_never_probes_the_starcore_itself() {
        let mut asked = Vec::new();
        let _ = lava_absorb([3, 4, 5], |pos| {
            asked.push(pos);
            LavaCell::Other
        });
        assert!(!asked.contains(&[3, 4, 5]));
    }

    /// Every one of the six face-adjacent cells is probed: water on any face
    /// turns `blazing_starcore_block` back into `starcore_block`.
    #[test]
    fn water_on_any_of_the_six_faces_reverts_blazing_starcore() {
        for step in DIRECTIONS {
            let water = [10 + step[0], 20 + step[1], -30 + step[2]];
            assert!(
                blazing_water_revert([10, 20, -30], |cell| cell == water, false),
                "water at {step:?} must revert the blazing block"
            );
        }
    }

    /// No water near and no water in the block's own state: it stays blazing.
    #[test]
    fn blazing_starcore_with_no_water_stays_blazing() {
        assert!(!blazing_water_revert([10, 20, -30], |_| false, false));
    }

    /// The jar also checks the block's own fluid state (`state.getFluidState()`),
    /// so a waterlogged placement reverts even with dry neighbours.
    #[test]
    fn water_in_the_starcore_state_itself_reverts_it() {
        assert!(blazing_water_revert([10, 20, -30], |_| false, true));
    }

    /// Water two blocks away (not face-adjacent) must not revert the block.
    #[test]
    fn distant_water_does_not_revert_blazing_starcore() {
        assert!(!blazing_water_revert(
            [10, 20, -30],
            |cell| cell == [12, 20, -30],
            false
        ));
    }
}

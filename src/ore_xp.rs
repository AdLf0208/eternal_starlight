//! The ores' experience drops (`DropExperienceBlock`/`RedStoneOreBlock` in the
//! jar), answered by one block part.
//!
//! This pin's `BlockProperties` has no experience declaration field, and the
//! engine's fallback samples by the block's own name (`break_experience`),
//! which knows only vanilla ids - so a mod ore drops none. `BlockPart::exp_drop`
//! is the pin's surface for it: the part answers the ore's `UniformInt` range
//! from [`crate::runtime::ORE_EXPERIENCE`], clamped by the engine to 0..=32767.
//! Silk touch is zeroed by the engine after the answer, as vanilla does.

use mod_api::{BlockPart, ExpDropEvent, LevelHost, Registrar};

use crate::runtime;

/// The part on every carried ore: its answer is that ore's jar range.
pub(crate) struct OreExperience;

#[mod_api::horizon_part]
impl BlockPart for OreExperience {
    fn exp_drop(&self, level: &dyn LevelHost, event: &mut ExpDropEvent<'_>) -> Option<i32> {
        let block = level.state_block(event.state)?;
        let (min, max) = runtime::ore_experience(block)?;
        let pos = [event.pos.x, event.pos.y, event.pos.z];
        Some(runtime::experience_draw(min, max, block, pos))
    }
}

/// Attach the part to every ore the runtime table names.
pub(crate) fn declare(r: &mut dyn Registrar) {
    for ore in runtime::ORE_EXPERIENCE {
        let block = r.block_key(ore.block);
        r.block_part(block, OreExperience);
    }
}

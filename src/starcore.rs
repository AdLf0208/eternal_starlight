//! `starcore_block`'s lava absorb (the jar's `StarcoreBlock`): a neighbour
//! update schedules a block tick; the tick runs vanilla's breadth-first
//! traversal over connected lava (6 deep, 65 accepted, [`runtime::lava_absorb`]),
//! drains it and turns the block into `blazing_starcore_block`.
//!
//! The search itself is pure and unit-tested in `runtime`; this file is the
//! glue: it answers the search's probe from the level's fluid states and
//! applies its result through the level's block writes. The jar's own class
//! (`StarcoreBlock.java` at the upstream clone e5e69cc) does the same in
//! `onPlace`/`neighborChanged`: this pin has no part hook for the placed block
//! itself, so only a neighbour update starts it (notes.md records the gap).

use mod_api::{
    BlockKey, BlockPart, BlockUpdateFlags, Flow, FluidKey, LevelTicksHost, LevelWriteHost,
    NeighborChangedEvent, Registrar, TickBlockEvent,
};

use crate::runtime;

/// The id the part attaches to.
pub(crate) const STARCORE: &str = "eternal_starlight:starcore_block";
/// What the block becomes when the search drains at least one lava cell.
pub(crate) const BLAZING: &str = "eternal_starlight:blazing_starcore_block";

/// The part on `starcore_block`: the keys it writes and the fluid it searches.
pub(crate) struct StarcoreLava {
    starcore: BlockKey,
    blazing: BlockKey,
    lava: FluidKey,
    air: BlockKey,
}

impl StarcoreLava {
    /// Run one search from `pos` and apply it: drain every accepted lava cell,
    /// then swap the block. Returns whether the block converted.
    fn absorb(&self, level: &mut dyn LevelWriteHost, pos: [i32; 3]) -> bool {
        let plan = runtime::lava_absorb(pos, |cell| match level.fluid_state(cell) {
            Some(fluid) if fluid.fluid == self.lava => runtime::LavaCell::Lava,
            _ => runtime::LavaCell::Other,
        });
        if !plan.convert {
            return false;
        }
        // The jar's predicate drains each lava cell it accepts: a LiquidBlock
        // source is picked up and a flowing one set to air, both leaving air.
        // A cell holding lava in another block (a lava cauldron) is counted but
        // not drained - notes.md records the difference.
        if let Some(air) = level.block_state_default(self.air) {
            for cell in &plan.lava {
                let liquid = level
                    .block_state(*cell)
                    .and_then(|state| level.state_block(state))
                    .is_some_and(|id| id == "minecraft:lava");
                if liquid {
                    level.set_block(
                        *cell,
                        air,
                        BlockUpdateFlags::NEIGHBORS | BlockUpdateFlags::CLIENTS,
                    );
                }
            }
        }
        // The jar writes the new block with UPDATE_CLIENTS only.
        level
            .block_state_default(self.blazing)
            .is_some_and(|state| level.set_block(pos, state, BlockUpdateFlags::CLIENTS))
    }
}

#[mod_api::horizon_part]
impl BlockPart for StarcoreLava {
    /// A neighbour changed: run the search on the next tick, where the part may
    /// write (this hook's level is read-only). The jar runs it immediately; a
    /// zero-delay tick is the pin's closest moment.
    fn neighbor_changed(&self, level: &mut dyn LevelTicksHost, event: &mut NeighborChangedEvent) {
        let _ =
            level.schedule_block_tick([event.pos.x, event.pos.y, event.pos.z], self.starcore, 0);
    }

    /// The scheduled search: drain the lava and swap the block.
    fn tick_block(&self, level: &mut dyn LevelWriteHost, event: &mut TickBlockEvent) -> Flow {
        self.absorb(level, [event.pos.x, event.pos.y, event.pos.z]);
        Flow::Continue
    }
}

/// Attach the part to the carried starcore block.
pub(crate) fn declare(r: &mut dyn Registrar) {
    let starcore = r.block_key(STARCORE);
    let part = StarcoreLava {
        starcore,
        blazing: r.block_key(BLAZING),
        lava: r.fluid_key("minecraft:lava"),
        air: r.block_key("minecraft:air"),
    };
    r.block_part(starcore, part);
}

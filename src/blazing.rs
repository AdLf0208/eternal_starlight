//! `blazing_starcore_block`'s two class behaviours (`BlazingStarcoreBlock.java`):
//! water on any of its six faces (or in its own state) reverts it to
//! `starcore_block` at placement (`on_place`, standing in for the pin's
//! same-block-only `state_for_placement`) and in `update_shape`, and a pickaxe
//! right-click destroys it without drops and puts `starcore_light` in its place.
//!
//! The fluid predicate is pure and unit-tested in [`crate::runtime`]; this file
//! is the glue reading the level's fluid states and applying the writes.

use mod_api::{
    BlockKey, BlockPart, BlockUpdateFlags, EquipmentSlot, Flow, FluidKey, Hand, Identifier,
    InteractionResult, LevelHost, LevelTicksHost, LevelWriteHost, OnPlaceEvent, Registrar,
    ServerHost, UpdateShapeEvent, UseItemOnEvent,
};

use crate::runtime;

/// The block this part attaches to.
pub(crate) const BLAZING: &str = "eternal_starlight:blazing_starcore_block";
/// The tag the jar checks in `useItemOn` (`ItemTags.PICKAXES`).
const PICKAXES: &str = "minecraft:pickaxes";

/// The part on `blazing_starcore_block`: the block it reverts to, the block a
/// pickaxe leaves, and the fluid id of water.
pub(crate) struct BlazingStarcore {
    starcore: BlockKey,
    light: BlockKey,
    water: FluidKey,
}

impl BlazingStarcore {
    /// The jar's `isAffectedByFluid(..., FluidTags.WATER)`: any of the six
    /// face-adjacent fluid states, or the block's own state's fluid, is water.
    /// `own_water` is the state's fluid (`state.getFluidState()`); a solid
    /// block in the world has an empty fluid there, so `update_shape` passes
    /// false while `state_for_placement` forwards the placement's fluid.
    fn affected(&self, level: &dyn LevelHost, pos: [i32; 3], own_water: bool) -> bool {
        runtime::blazing_water_revert(
            pos,
            |cell| {
                level
                    .fluid_state(cell)
                    .is_some_and(|f| f.fluid == self.water)
            },
            own_water,
        )
    }
}

#[mod_api::horizon_part]
impl BlockPart for BlazingStarcore {
    /// `BlockBehaviour.updateShape`: water arriving next to the block turns it
    /// back into `starcore_block`'s default state. Answer only when water is
    /// present, leaving vanilla's answer otherwise.
    fn update_shape(
        &self,
        level: &mut dyn LevelTicksHost,
        event: &mut UpdateShapeEvent,
    ) -> Option<mod_api::BlockState> {
        if !self.affected(level, [event.pos.x, event.pos.y, event.pos.z], false) {
            return None;
        }
        level.block_state_default(self.starcore)
    }

    /// `BlockBehaviour.onPlace` standing in for the jar's
    /// `getStateForPlacement`: at this pin `state_for_placement` only accepts
    /// an answer that is a state of the same block being placed
    /// (`horizon-world/src/level/place.rs`: `self.b.block(new) == block`), so
    /// the jar's cross-block answer (`starcore_block`) is applied here, in the
    /// same write that lands the blazing block.
    fn on_place(&self, level: &mut dyn LevelWriteHost, event: &mut OnPlaceEvent) -> Flow {
        if self.affected(level, [event.pos.x, event.pos.y, event.pos.z], false)
            && let Some(starcore) = level.block_state_default(self.starcore)
        {
            level.set_block(
                [event.pos.x, event.pos.y, event.pos.z],
                starcore,
                BlockUpdateFlags::NEIGHBORS | BlockUpdateFlags::CLIENTS,
            );
        }
        Flow::Continue
    }

    /// `BlockBehaviour.useItemOn`: a pickaxe destroys the blazing block with
    /// no drops, places `starcore_light`, and loses one durability.
    fn use_item_on(
        &self,
        host: &mut dyn ServerHost,
        event: &mut UseItemOnEvent<'_>,
    ) -> Option<InteractionResult> {
        let stack = event.click.stack?;
        let pickaxes = Identifier::parse(PICKAXES).ok()?;
        let tag = host.tags().key(&pickaxes)?;
        if !host.tags().is_in_tag(stack.item(), tag).unwrap_or(false) {
            return None;
        }
        let level = host.level(event.click.dimension.key().id())?;
        let pos = event.click.pos;
        let _ = level.destroy_block(host, pos, false, Some(stack), false);
        if let Some(light) = host.block_state_default(self.light) {
            let _ = level.set_block(
                host,
                pos,
                light,
                BlockUpdateFlags::NEIGHBORS | BlockUpdateFlags::CLIENTS,
            );
        }
        let slot = match event.click.hand {
            Hand::Main => EquipmentSlot::MainHand,
            Hand::Off => EquipmentSlot::OffHand,
        };
        if let Ok(id) = u32::try_from(event.click.player_entity_id)
            && let Some(player) = host.entity(id)
            && let Some(living) = host.living(player)
        {
            let _ = living.hurt_and_break(host, slot, 1);
        }
        Some(InteractionResult::SuccessServer)
    }
}

/// Attach the part to the carried blazing starcore block.
pub(crate) fn declare(r: &mut dyn Registrar) {
    let blazing = r.block_key(BLAZING);
    let part = BlazingStarcore {
        starcore: r.block_key("eternal_starlight:starcore_block"),
        light: r.block_key("eternal_starlight:starcore_light"),
        water: r.fluid_key("minecraft:water"),
    };
    r.block_part(blazing, part);
}

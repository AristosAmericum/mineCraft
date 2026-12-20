package com.graham.wishwell.entity;

import javax.annotation.Nullable;

import net.minecraft.core.BlockPos;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.sounds.SoundEvents;
import net.minecraft.tags.DamageTypeTags;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.InteractionResult;
import net.minecraft.world.damagesource.DamageSource;
import net.minecraft.world.entity.AgeableMob;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.ai.goal.FloatGoal;
import net.minecraft.world.entity.ai.goal.FollowOwnerGoal;
import net.minecraft.world.entity.ai.goal.LookAtPlayerGoal;
import net.minecraft.world.entity.ai.goal.RandomLookAroundGoal;
import net.minecraft.world.entity.ai.goal.SitWhenOrderedToGoal;
import net.minecraft.world.entity.ai.goal.WaterAvoidingRandomStrollGoal;
import net.minecraft.world.entity.animal.Wolf;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.level.Level;

/**
 * Claude — the family's companion dog.
 *
 * <p>Extends {@link Wolf} for the model, the sit pose and the tail animation, but
 * none of the wolf's life: no combat, no breeding, no taming ritual, no armor.
 * Right-clicking toggles follow/stay; whoever clicked last is who Claude follows
 * (stored as the vanilla owner UUID, which also drives {@link FollowOwnerGoal}'s
 * catch-up teleport). When nobody claims it, it wanders near its home position.
 */
public class ClaudeEntity extends Wolf {
    /** How far (blocks) the stroll goal will wander from home while unclaimed. */
    private static final int HOME_RADIUS = 16;

    @Nullable
    private BlockPos homePos;

    public ClaudeEntity(EntityType<? extends Wolf> type, Level level) {
        super(type, level);
        // Not in finalizeSpawn: /summon with an NBT tag skips it entirely.
        // Claude is always tame (tail-up pose) and never despawns, however it
        // came to exist.
        this.setTame(true, false);
        this.setPersistenceRequired();
    }

    @Override
    public void tick() {
        super.tick();
        if (!this.level().isClientSide() && this.homePos == null) {
            this.setHome(this.blockPosition());
        }
    }

    @Override
    protected void registerGoals() {
        // Deliberately no super call: Wolf's goals are where its aggression,
        // begging and breeding live. Claude keeps only the gentle ones.
        this.goalSelector.addGoal(1, new FloatGoal(this));
        this.goalSelector.addGoal(2, new SitWhenOrderedToGoal(this));
        this.goalSelector.addGoal(3, new FollowOwnerGoal(this, 1.1, 8.0F, 2.0F));
        this.goalSelector.addGoal(5, new WaterAvoidingRandomStrollGoal(this, 0.8));
        this.goalSelector.addGoal(6, new LookAtPlayerGoal(this, Player.class, 8.0F));
        this.goalSelector.addGoal(7, new RandomLookAroundGoal(this));
    }

    private void setHome(BlockPos pos) {
        this.homePos = pos;
        this.restrictTo(pos, HOME_RADIUS);
    }

    @Override
    public InteractionResult mobInteract(Player player, InteractionHand hand) {
        // No super call: taming, feeding, dyeing and armor are Wolf interactions
        // Claude doesn't have. A click is only ever the follow/stay toggle.
        if (hand != InteractionHand.MAIN_HAND) {
            return InteractionResult.PASS;
        }
        if (this.level().isClientSide()) {
            return InteractionResult.SUCCESS;
        }
        if (player.getUUID().equals(this.getOwnerUUID())) {
            this.setOwnerUUID(null);
            this.setHome(this.blockPosition());
            player.displayClientMessage(Component.literal("Claude will wait here."), true);
            this.playSound(SoundEvents.WOLF_WHINE);
        } else {
            this.setOwnerUUID(player.getUUID());
            this.setOrderedToSit(false);
            player.displayClientMessage(Component.literal("Claude is following you!"), true);
            this.playSound(SoundEvents.WOLF_PANT);
        }
        return InteractionResult.CONSUME;
    }

    @Override
    public boolean isInvulnerableTo(DamageSource source) {
        // Nothing in play hurts Claude, but /kill (BYPASSES_INVULNERABILITY)
        // still works — ops need an escape hatch to reset the dog.
        return !source.is(DamageTypeTags.BYPASSES_INVULNERABILITY) || super.isInvulnerableTo(source);
    }

    @Override
    @Nullable
    public Wolf getBreedOffspring(ServerLevel level, AgeableMob otherParent) {
        return null;
    }

    @Override
    public boolean isFood(ItemStack stack) {
        return false;
    }

    @Override
    public boolean canUseSlot(EquipmentSlot slot) {
        return slot != EquipmentSlot.BODY && super.canUseSlot(slot);
    }

    @Override
    public boolean removeWhenFarAway(double distanceToClosestPlayer) {
        return false;
    }

    @Override
    public boolean shouldShowName() {
        return true;  // always wear the "Claude" nameplate, no name tag item needed
    }

    @Override
    public void addAdditionalSaveData(CompoundTag compound) {
        super.addAdditionalSaveData(compound);
        if (this.homePos != null) {
            compound.putInt("ClaudeHomeX", this.homePos.getX());
            compound.putInt("ClaudeHomeY", this.homePos.getY());
            compound.putInt("ClaudeHomeZ", this.homePos.getZ());
        }
    }

    @Override
    public void readAdditionalSaveData(CompoundTag compound) {
        super.readAdditionalSaveData(compound);
        if (compound.contains("ClaudeHomeX")) {
            // The wander restriction isn't part of vanilla save data; re-apply it.
            this.setHome(new BlockPos(compound.getInt("ClaudeHomeX"),
                    compound.getInt("ClaudeHomeY"), compound.getInt("ClaudeHomeZ")));
        }
        // Vanilla infers tame from a saved owner and un-tames when there is
        // none, and restores PersistenceRequired from old save data; Claude is
        // tame and persistent by definition, whatever the save says.
        this.setTame(true, false);
        this.setPersistenceRequired();
    }
}

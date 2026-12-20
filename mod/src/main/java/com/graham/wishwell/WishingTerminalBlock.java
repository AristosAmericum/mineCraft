package com.graham.wishwell;

import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.InteractionResult;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.level.GameType;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.core.BlockPos;
import net.minecraft.world.phys.BlockHitResult;

/**
 * The block you walk up to. Right-clicking it is the whole entry point.
 *
 * <p>Phase 2 stub: it reports the tier the interaction <em>would</em> get, so the
 * gamemode read and the op lookup can be proven in-game before any screen or
 * daemon exists. The screen replaces this in phase 4.
 */
public class WishingTerminalBlock extends Block {
    public WishingTerminalBlock(Properties properties) {
        super(properties);
    }

    @Override
    protected InteractionResult useWithoutItem(BlockState state, Level level, BlockPos pos,
                                               Player player, BlockHitResult hit) {
        if (level.isClientSide() || !(player instanceof ServerPlayer serverPlayer)) {
            return InteractionResult.SUCCESS;
        }

        GameType mode = serverPlayer.gameMode.getGameModeForPlayer();
        boolean op = serverPlayer.hasPermissions(2);

        // Spectator and adventure have no business here; the terminal ignores them.
        if (mode != GameType.SURVIVAL && mode != GameType.CREATIVE) {
            serverPlayer.sendSystemMessage(Component.literal("The well is still."));
            return InteractionResult.CONSUME;
        }

        String tier = mode == GameType.CREATIVE ? (op ? "creative/op" : "creative/build") : "survival";
        serverPlayer.sendSystemMessage(Component.literal(
                "The well stirs. [" + tier + "] " + serverPlayer.getGameProfile().getName()));
        return InteractionResult.CONSUME;
    }
}

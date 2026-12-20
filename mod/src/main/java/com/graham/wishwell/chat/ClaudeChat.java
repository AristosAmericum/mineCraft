package com.graham.wishwell.chat;

import java.util.Comparator;

import com.graham.wishwell.WishWell;
import com.graham.wishwell.entity.ClaudeEntity;
import net.minecraft.server.level.ServerPlayer;
import net.neoforged.bus.api.SubscribeEvent;
import net.neoforged.fml.common.EventBusSubscriber;
import net.neoforged.neoforge.event.ServerChatEvent;
import net.neoforged.neoforge.event.server.ServerStoppingEvent;

/**
 * Claude hears chat spoken near the dog. The player's message still goes to chat
 * normally (the event is never cancelled); if a Claude entity is within earshot
 * the text is also forwarded to the daemon, and the reply arrives as chat.
 */
@EventBusSubscriber(modid = WishWell.MODID)
public final class ClaudeChat {
    /** How close (blocks) the dog must be to the speaker to hear them. */
    private static final double HEAR_RADIUS = 16.0;

    private ClaudeChat() {
    }

    @SubscribeEvent
    static void onChat(ServerChatEvent event) {
        ServerPlayer player = event.getPlayer();
        // The nearest dog is the one addressed; its name (a name tag can rename
        // it) becomes the chat prefix and travels with the request.
        player.serverLevel()
                .getEntitiesOfClass(ClaudeEntity.class, player.getBoundingBox().inflate(HEAR_RADIUS))
                .stream()
                .min(Comparator.comparingDouble(player::distanceToSqr))
                .ifPresent(dog -> DaemonClient.ask(player, event.getRawText(), dog.getName().getString()));
    }

    @SubscribeEvent
    static void onServerStopping(ServerStoppingEvent event) {
        DaemonClient.shutdown();
    }
}

package com.graham.wishwell.client;

import com.graham.wishwell.WishWell;
import net.neoforged.api.distmarker.Dist;
import net.neoforged.bus.api.SubscribeEvent;
import net.neoforged.fml.common.EventBusSubscriber;
import net.neoforged.neoforge.client.event.EntityRenderersEvent;

/** Client-only registrations. Never classloaded on the dedicated server. */
@EventBusSubscriber(modid = WishWell.MODID, value = Dist.CLIENT)
public final class WishWellClient {
    private WishWellClient() {
    }

    @SubscribeEvent
    static void onRegisterRenderers(EntityRenderersEvent.RegisterRenderers event) {
        event.registerEntityRenderer(WishWell.CLAUDE.get(), ClaudeRenderer::new);
    }
}

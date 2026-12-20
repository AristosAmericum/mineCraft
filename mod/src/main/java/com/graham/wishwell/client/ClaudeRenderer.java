package com.graham.wishwell.client;

import com.graham.wishwell.WishWell;
import net.minecraft.client.renderer.entity.EntityRendererProvider;
import net.minecraft.client.renderer.entity.WolfRenderer;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.world.entity.animal.Wolf;

/**
 * The vanilla wolf renderer with one change: every Claude wears claude.png.
 * Overriding {@link #getTextureLocation} is the single point where 1.21's
 * per-variant wolf textures are chosen, so this bypasses the variant system.
 */
public class ClaudeRenderer extends WolfRenderer {
    private static final ResourceLocation TEXTURE =
            ResourceLocation.fromNamespaceAndPath(WishWell.MODID, "textures/entity/claude.png");

    public ClaudeRenderer(EntityRendererProvider.Context context) {
        super(context);
    }

    @Override
    public ResourceLocation getTextureLocation(Wolf wolf) {
        return TEXTURE;
    }
}

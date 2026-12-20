package com.graham.wishwell;

import com.graham.wishwell.entity.ClaudeEntity;
import com.mojang.logging.LogUtils;
import net.minecraft.core.registries.Registries;
import net.minecraft.network.chat.Component;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.MobCategory;
import net.minecraft.world.entity.ai.attributes.Attributes;
import net.minecraft.world.entity.animal.Wolf;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.CreativeModeTab;
import net.minecraft.world.item.Item;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.SoundType;
import net.minecraft.world.level.block.state.BlockBehaviour;
import net.minecraft.world.level.material.MapColor;
import net.neoforged.bus.api.IEventBus;
import net.neoforged.fml.ModContainer;
import net.neoforged.fml.common.Mod;
import net.neoforged.neoforge.event.entity.EntityAttributeCreationEvent;
import net.neoforged.neoforge.registries.DeferredBlock;
import net.neoforged.neoforge.registries.DeferredHolder;
import net.neoforged.neoforge.registries.DeferredItem;
import net.neoforged.neoforge.registries.DeferredRegister;
import org.slf4j.Logger;

/**
 * Wishing Well — Claude living inside the family world.
 *
 * <p>Two front ends are registered: the Wishing Terminal block (an inert stub —
 * right-clicking only reports which tier the interaction would get) and Claude the
 * dog ({@link ClaudeEntity}), a companion that hears chat spoken near it and
 * answers through the wish daemon. The dog is summoned once by an op with
 * {@code /summon wishwell:claude}.
 *
 * <p>The split keeps this mod thin. Every decision about what Claude may say or
 * do lives in a daemon on the server host rather than in the jar, because
 * changing a jar means rebuilding the client pack and updating every machine that
 * plays, while changing the daemon costs nothing.
 */
@Mod(WishWell.MODID)
public class WishWell {
    public static final String MODID = "wishwell";
    public static final Logger LOGGER = LogUtils.getLogger();

    public static final DeferredRegister.Blocks BLOCKS = DeferredRegister.createBlocks(MODID);
    public static final DeferredRegister.Items ITEMS = DeferredRegister.createItems(MODID);
    public static final DeferredRegister<CreativeModeTab> TABS =
            DeferredRegister.create(Registries.CREATIVE_MODE_TAB, MODID);
    public static final DeferredRegister<EntityType<?>> ENTITY_TYPES =
            DeferredRegister.create(Registries.ENTITY_TYPE, MODID);

    public static final DeferredHolder<EntityType<?>, EntityType<ClaudeEntity>> CLAUDE =
            ENTITY_TYPES.register("claude", () -> EntityType.Builder
                    .of(ClaudeEntity::new, MobCategory.CREATURE)
                    .sized(0.6F, 0.85F)  // vanilla wolf dimensions
                    .eyeHeight(0.68F)
                    .fireImmune()
                    .clientTrackingRange(10)
                    .build("claude"));

    public static final DeferredBlock<Block> WISHING_TERMINAL = BLOCKS.registerBlock(
            "wishing_terminal",
            WishingTerminalBlock::new,
            BlockBehaviour.Properties.of()
                    .mapColor(MapColor.COLOR_BLACK)
                    .strength(-1.0F, 3600000.0F)  // unbreakable: the terminal is placed, never mined
                    .sound(SoundType.STONE)
                    .lightLevel(state -> 7));

    public static final DeferredItem<BlockItem> WISHING_TERMINAL_ITEM =
            ITEMS.registerSimpleBlockItem("wishing_terminal", WISHING_TERMINAL);

    public static final DeferredHolder<CreativeModeTab, CreativeModeTab> TAB = TABS.register(
            "wishwell",
            () -> CreativeModeTab.builder()
                    .title(Component.translatable("itemGroup.wishwell"))
                    .icon(() -> WISHING_TERMINAL_ITEM.get().getDefaultInstance())
                    .displayItems((params, output) -> output.accept(WISHING_TERMINAL_ITEM.get()))
                    .build());

    public WishWell(IEventBus modBus, ModContainer container) {
        BLOCKS.register(modBus);
        ITEMS.register(modBus);
        TABS.register(modBus);
        ENTITY_TYPES.register(modBus);
        modBus.addListener(WishWell::onEntityAttributes);
    }

    private static void onEntityAttributes(EntityAttributeCreationEvent event) {
        event.put(CLAUDE.get(), Wolf.createAttributes()
                .add(Attributes.MAX_HEALTH, 40.0)
                .build());
    }
}

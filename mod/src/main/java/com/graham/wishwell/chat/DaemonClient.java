package com.graham.wishwell.chat;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.graham.wishwell.WishWell;
import net.minecraft.ChatFormatting;
import net.minecraft.network.chat.Component;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicLong;
import java.util.stream.Stream;

/**
 * The mod's half of the conversation with the wish daemon on the mini.
 *
 * <p>One POST per heard chat line; the reply comes back as NDJSON
 * ({@code {"type":"chunk","text":…}} lines, then {@code {"type":"done"}}) and each
 * chunk lands in chat as a gold {@code <Claude>} message. Everything runs off the
 * tick thread; only {@link MinecraftServer#execute} touches game state. The daemon
 * owns every policy decision — persona, rate limits, chunking — so the jar never
 * needs to change to tune them.
 */
public final class DaemonClient {
    private static final URI ENDPOINT =
            URI.create(System.getProperty("wishwell.daemon.url", "http://127.0.0.1:8126/npc-chat"));
    /** Sanity cap; the daemon chunks on sentence boundaries and stays well under this. */
    private static final int MAX_CHUNKS = 8;
    private static final long NAP_COOLDOWN_MS = 60_000;

    // Reply streams are consumed here. This must NOT also be the HttpClient's
    // executor: a single thread can't both deliver response bytes and block
    // reading them.
    private static final ExecutorService RELAY = Executors.newSingleThreadExecutor(task -> {
        Thread thread = new Thread(task, "wishwell-claude-relay");
        thread.setDaemon(true);
        return thread;
    });
    private static final HttpClient CLIENT =
            HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(2)).build();

    private static final Set<UUID> IN_FLIGHT = ConcurrentHashMap.newKeySet();
    private static final AtomicLong LAST_NAP = new AtomicLong();

    private DaemonClient() {
    }

    static void ask(ServerPlayer player, String message, String dogName) {
        UUID id = player.getUUID();
        if (!IN_FLIGHT.add(id)) {
            return;  // one question in flight per player; extra lines are just chat
        }
        MinecraftServer server = player.getServer();

        JsonObject payload = new JsonObject();
        payload.addProperty("player", player.getGameProfile().getName());
        payload.addProperty("uuid", id.toString());
        payload.addProperty("npc_name", dogName);
        payload.addProperty("message", message);
        payload.addProperty("gamemode", player.gameMode.getGameModeForPlayer().getName());
        payload.addProperty("op", player.hasPermissions(2));

        HttpRequest request = HttpRequest.newBuilder(ENDPOINT)
                .timeout(Duration.ofSeconds(90))
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(payload.toString()))
                .build();

        CLIENT.sendAsync(request, HttpResponse.BodyHandlers.ofLines())
                .thenAcceptAsync(response -> relay(server, response, dogName), RELAY)
                .whenComplete((unused, error) -> {
                    IN_FLIGHT.remove(id);
                    if (error != null) {
                        WishWell.LOGGER.warn("wish daemon unreachable: {}", error.toString());
                        nap(server, dogName);
                    }
                });
    }

    private static void relay(MinecraftServer server, HttpResponse<Stream<String>> response, String dogName) {
        if (response.statusCode() != 200) {
            WishWell.LOGGER.warn("wish daemon answered {}", response.statusCode());
            nap(server, dogName);
            return;
        }
        int sent = 0;
        try (Stream<String> lines = response.body()) {
            for (String line : (Iterable<String>) lines::iterator) {
                if (line.isBlank()) {
                    continue;
                }
                JsonObject reply = JsonParser.parseString(line).getAsJsonObject();
                String type = reply.has("type") ? reply.get("type").getAsString() : "";
                if ("done".equals(type)) {
                    break;
                }
                if ("chunk".equals(type)) {
                    say(server, dogName, reply.get("text").getAsString());
                    if (++sent >= MAX_CHUNKS) {
                        break;
                    }
                }
            }
        } catch (RuntimeException e) {
            WishWell.LOGGER.warn("bad wish daemon reply: {}", e.toString());
        }
        if (sent == 0) {
            nap(server, dogName);
        }
    }

    private static void say(MinecraftServer server, String dogName, String text) {
        Component message = Component.literal("<" + dogName + "> ").withStyle(ChatFormatting.GOLD)
                .append(Component.literal(text).withStyle(ChatFormatting.WHITE));
        server.execute(() -> server.getPlayerList().broadcastSystemMessage(message, false));
    }

    /** Daemon down or broken: say so gently, at most once a minute. */
    private static void nap(MinecraftServer server, String dogName) {
        long now = System.currentTimeMillis();
        long last = LAST_NAP.get();
        if (now - last < NAP_COOLDOWN_MS || !LAST_NAP.compareAndSet(last, now)) {
            return;
        }
        say(server, dogName, "...zzz... (napping right now)");
    }

    public static void shutdown() {
        RELAY.shutdownNow();
    }
}

package com.inbox2.app.engine

import uniffi.inbox2_core.FfiBridgeConfig
import uniffi.inbox2_core.FfiBridgeReply

/**
 * The NLU generation config, shared by the Bridge UI and the background triage worker
 * (iOS `VoiceEngineManager.bridgeConfig`). This is the single source of truth: the
 * Bridge's spoken turns and the worker that classifies/summarizes the backlog must run
 * on the same model, or summaries drift from what the assistant says.
 *
 * `generation` is `openai` only when [nluUsesOpenAI] says so; otherwise the on-device
 * path (`apple` is the FFI's name for "use the host's OnDeviceLlm" — on Android that's
 * LiteRT/Qwen), which never calls a cloud provider.
 */
// `concise` (default false) requests the terse headline brief — set only on the daily
// brief call from non-car mode. `weather` (default null) is the short line the core
// appends to a morning brief. Both are ignored by every non-brief Bridge call and the
// background triage worker, so the shared config is unchanged for them.
fun nluBridgeConfig(
    engine: EngineModel,
    prefs: VoicePrefs,
    concise: Boolean = false,
    weather: String? = null,
): FfiBridgeConfig {
    return if (nluUsesOpenAI(engine, prefs))
        FfiBridgeConfig(
            generation = "openai", openaiKey = prefs.openAIKey, model = null, onDeviceModel = null,
            concise = concise, weather = weather,
        )
    else
        FfiBridgeConfig(
            // The key rides along for the OpenAI voice only: the core never sends
            // on-device text generation to OpenAI.
            generation = "apple", openaiKey = prefs.openAIKey.takeIf { prefs.hasKey }, model = null,
            // The engine BridgeLLM will actually run (variant choice, resolved against
            // what's installed) — handed back per call and recorded as triage provenance.
            onDeviceModel = resolvedFreeNluModel(engine, prefs),
            concise = concise, weather = weather,
        )
}

/**
 * Whether briefs, summaries and replies are written by OpenAI. An on-device choice is
 * strict; with no choice made, OpenAI is used only when a key is stored and no free
 * model is on this phone (Android has no system model for text).
 */
fun nluUsesOpenAI(engine: EngineModel, prefs: VoicePrefs): Boolean = usesOpenAIForText(
    pickedOpenAI = prefs.lane(BridgeCapability.NLU) == BridgeLane.OPENAI,
    chosen = prefs.laneChosen(BridgeCapability.NLU),
    hasKey = prefs.hasKey,
    onDeviceReady = engine.effectiveLane(BridgeCapability.NLU.raw, BridgeLane.FREE, false) == BridgeLane.FREE.raw,
)

/**
 * The free NLU variant that would actually run: the chosen one when installed, else the
 * other installed variant (BridgeLLM's fallback), else the choice itself. Single source
 * for the config's `onDeviceModel` so provenance matches what BridgeLLM resolves.
 */
fun resolvedFreeNluModel(engine: EngineModel, prefs: VoicePrefs): String {
    val chosen = prefs.freeNluModel
    val other = if (chosen == BridgeModelIds.QWEN) BridgeModelIds.GEMMA else BridgeModelIds.QWEN
    return when {
        engine.modelPath(chosen) != null -> chosen
        engine.modelPath(other) != null -> other
        else -> chosen
    }
}

/**
 * Map a Bridge reply to the text to speak. An OpenAI error with no text becomes spoken
 * guidance instead of silence. Shared by the phone Bridge screen and the Android Auto car
 * screen so the wording can't drift (iOS's equivalent is BridgeBrain.map).
 */
fun bridgeReplyText(reply: FfiBridgeReply): String {
    val err = reply.openaiError
    return if (!err.isNullOrEmpty() && reply.text.isBlank()) {
        "OpenAI sent an error: $err. Check your key under On-device AI in Settings."
    } else {
        reply.text
    }
}

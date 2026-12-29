// The AI chats that are protected without asking. `node tools/build.mjs` writes them into the
// manifest. Left out on purpose: sites of which only a part is a chat (github.com/copilot), and app
// builders with a form for secrets of their own (Replit, Lovable, Bolt), where a placeholder would be
// stored as the key. The popup adds any site.
export const SITES = [
  "chatgpt.com", "chat.openai.com", "platform.openai.com",
  "claude.ai", "console.anthropic.com", "platform.claude.com",
  // Google
  "gemini.google.com", "business.gemini.google", "aistudio.google.com", "notebooklm.google.com",
  "jules.google.com",
  // Microsoft
  "copilot.microsoft.com", "m365.cloud.microsoft", "copilot.cloud.microsoft", "ai.azure.com",
  // Others
  "*.perplexity.ai", "grok.com", "grok.x.ai", "chat.mistral.ai", "console.mistral.ai",
  "chat.deepseek.com", "poe.com", "openrouter.ai", "*.kimi.com", "chat.qwen.ai", "*.doubao.com",
  "chat.z.ai", "you.com", "*.phind.com", "duck.ai", "*.meta.ai", "character.ai", "pi.ai",
  "console.groq.com", "dashboard.cohere.com", "chat.together.ai", "lmarena.ai", "t3.chat",
  "*.typingmind.com", "lumo.proton.me", "venice.ai", "manus.im", "*.genspark.ai", "app.langdock.com",
  "dust.tt", "app.glean.com",
];

/** The frames in which ChatGPT and Claude run what they wrote. */
export const FRAME_SITES = ["*.oaiusercontent.com", "*.claudeusercontent.com"];

export const matchPattern = (site) => `https://${site}/*`;

/** Whether `host` is one of `names`; `*.example.com` covers the domain and everything below it. */
export const covers = (names, host) => names.some((name) =>
  host === name.replace(/^\*\./, "") || (name.startsWith("*.") && host.endsWith(name.slice(1))));

const FILES = {
  main: ["content/page-hook.js"],
  isolated: ["content/notice.js", "content/editor.js", "content/files.js", "content/guard.js"],
};

/** The entries for `content_scripts` in the manifest. */
export const manifestScripts = () => {
  const common = {
    matches: [...SITES, ...FRAME_SITES].map(matchPattern), run_at: "document_start", all_frames: true,
    match_origin_as_fallback: true,
  };
  return [{ ...common, world: "MAIN", js: FILES.main }, { ...common, js: FILES.isolated }];
};

/** The same for `chrome.scripting`, for the sites a user or a policy added. */
export const registeredScripts = (matches) => {
  const common = {
    matches, runAt: "document_start", allFrames: true, matchOriginAsFallback: true,
    persistAcrossSessions: true,
  };
  return [
    { ...common, id: "added-main", world: "MAIN", js: FILES.main },
    { ...common, id: "added-isolated", world: "ISOLATED", js: FILES.isolated },
  ];
};

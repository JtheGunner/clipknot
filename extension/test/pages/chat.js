// A chat page: a field, a send button, attachments, answers with a copy button.
import { editors } from "./editors.js";

const post = (path, body) => fetch(path, { method: "POST", body: JSON.stringify(body) });

const kind = new URLSearchParams(location.search).get("editor") ?? "textarea";
const box = document.getElementById("composer");
const send = () => {
  const text = editor.text();
  if (!text.trim()) return;
  post("/send", { text });
  editor.clear();
};
const editor = editors[kind](box, send);
window.editorText = () => editor.text();

const button = document.createElement("button");
button.id = "send";
button.type = "button";
button.setAttribute("aria-label", "Send prompt");
button.textContent = "↑";
button.onclick = send;
box.append(button);

const upload = async (files) => {
  for (const file of files) await post("/upload", { name: file.name, text: await file.text() });
};
document.addEventListener("paste", (event) => {
  if (event.clipboardData.files.length) { event.preventDefault(); upload(event.clipboardData.files); }
});
document.addEventListener("dragover", (event) => event.preventDefault());
document.addEventListener("drop", (event) => {
  if (event.dataTransfer.files.length) { event.preventDefault(); upload(event.dataTransfer.files); }
});
document.getElementById("attach").onclick = () => {
  // In no document, as most sites do it.
  const input = document.createElement("input");
  input.type = "file";
  input.multiple = true;
  input.onchange = () => upload(input.files);
  input.click();
};

window.answer = (text) => {
  const item = document.createElement("article");
  const code = document.createElement("pre");
  code.textContent = text;
  code.className = "answer";
  const copy = document.createElement("button");
  copy.className = "copy";
  copy.textContent = "Copy";
  copy.onclick = async () => {
    await navigator.clipboard.writeText(text);
    copy.textContent = "Copied";
  };
  const rich = document.createElement("button");
  rich.className = "copy-rich";
  rich.textContent = "Copy rich";
  rich.onclick = () => navigator.clipboard.write([new ClipboardItem({
    "text/plain": new Blob([text], { type: "text/plain" }), "text/html": new Blob([`<b>${text}</b>`], { type: "text/html" }),
  })]);
  item.append(code, copy, rich);
  document.getElementById("answers").append(item);
};
document.body.dataset.ready = "true";

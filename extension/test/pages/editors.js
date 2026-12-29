// The kinds of text fields chat sites use. Each returns `{text(), clear()}`.
import { baseKeymap } from "prosemirror-commands";
import { history as proseHistory, undo } from "prosemirror-history";
import { keymap } from "prosemirror-keymap";
import { schema } from "prosemirror-schema-basic";
import { EditorState } from "prosemirror-state";
import { EditorView } from "prosemirror-view";
import { createEmptyHistoryState, registerHistory } from "@lexical/history";
import { registerPlainText } from "@lexical/plain-text";
import {
  $createParagraphNode, $getRoot, COMMAND_PRIORITY_CRITICAL, KEY_ENTER_COMMAND, createEditor,
} from "lexical";
import { createElement, useState } from "react";
import { createRoot } from "react-dom/client";

const onEnter = (node, send) => node.addEventListener("keydown", (event) => {
  if (event.key === "Enter" && !event.shiftKey) { event.preventDefault(); send(); }
});

export const editors = {
  textarea(box, send) {
    const field = document.createElement("textarea");
    field.id = "field";
    box.append(field);
    onEnter(field, send);
    return { text: () => field.value, clear: () => { field.value = ""; } };
  },

  react(box, send) {
    let text = "";
    let clear;
    const Field = () => {
      const [value, setValue] = useState("");
      text = value;
      clear = () => setValue("");
      return createElement("textarea", {
        id: "field", value, onChange: (event) => setValue(event.target.value),
        onKeyDown: (event) => { if (event.key === "Enter" && !event.shiftKey) { event.preventDefault(); send(); } },
      });
    };
    const root = document.createElement("div");
    box.append(root);
    createRoot(root).render(createElement(Field));
    return { text: () => text, clear: () => clear() };
  },

  contenteditable(box, send) {
    const field = document.createElement("div");
    field.id = "field";
    field.contentEditable = "true";
    box.append(field);
    onEnter(field, send);
    return { text: () => field.innerText, clear: () => { field.textContent = ""; } };
  },

  prosemirror(box, send) {
    const view = new EditorView(box, {
      state: EditorState.create({
        schema,
        plugins: [
          proseHistory(), keymap({ "Mod-z": undo, Enter: () => { send(); return true; } }), keymap(baseKeymap),
        ],
      }),
    });
    view.dom.id = "field";
    return {
      text: () => view.state.doc.textBetween(0, view.state.doc.content.size, "\n"),
      clear: () => view.dispatch(view.state.tr.delete(0, view.state.doc.content.size)),
    };
  },

  lexical(box, send) {
    const field = document.createElement("div");
    field.id = "field";
    field.contentEditable = "true";
    box.append(field);
    const editor = createEditor({ namespace: "chat", onError: (error) => { throw error; } });
    editor.setRootElement(field);
    registerPlainText(editor);
    registerHistory(editor, createEmptyHistoryState(), 0);
    editor.registerCommand(KEY_ENTER_COMMAND, (event) => {
      if (event?.shiftKey) return false;
      event?.preventDefault();
      send();
      return true;
    }, COMMAND_PRIORITY_CRITICAL);
    return {
      text: () => editor.getEditorState().read(() => $getRoot().getTextContent()),
      clear: () => editor.update(() => { $getRoot().clear().append($createParagraphNode()); }),
    };
  },
};

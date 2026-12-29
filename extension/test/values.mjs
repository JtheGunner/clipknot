// Secrets for tests, put together at run time: a literal would be reported by secret scanners.
import { randomBytes } from "node:crypto";

const LETTERS = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz0123456789";
export const random = (length, alphabet = LETTERS) =>
  [...randomBytes(length)].map((byte) => alphabet[byte % alphabet.length]).join("");

export const github = () => ["gh", "p_", random(36)].join("");
export const openai = () => ["sk", "-proj-", random(48)].join("");
export const password = () => ["Som", "mer", random(4, "23456789"), random(4), "!"].join("");

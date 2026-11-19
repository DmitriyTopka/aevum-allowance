// viem is installed once, for web/lib. Take the two address helpers from that
// copy, so this package does not carry a second one.
import { createRequire } from "node:module";

const fromWeb = createRequire(new URL("../../web/package.json", import.meta.url));
export const { getAddress, isAddress } = fromWeb("viem");

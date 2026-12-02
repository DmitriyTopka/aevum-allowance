// viem is installed once, for web/lib. The parser there already imports the two
// address helpers, so this package takes them from it and carries no copy.
export { getAddress, isAddress } from "../../web/lib/parser.js";

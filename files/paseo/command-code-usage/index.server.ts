import type { PluginServerContext } from "@getpaseo/plugin/server";
import { discover, fetchUsage, inputSchema } from "./server/usage";

export default function contribute(server: PluginServerContext) {
  server.registerUsageSource({
    id: "command-code",
    label: "Command Code",
    providers: ["command-code"],
    input: inputSchema,
    discover,
    fetch: fetchUsage,
  });
  return () => {};
}

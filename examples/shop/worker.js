// The entry of the shop on Cloudflare Workers: app.com (npm run build), with the runtime
// of the npm package beam.com.
import app from "./app.com" with { type: "bytes" };
import { serve } from "beam.com";

// One Durable Object runs one VM for all requests: it has the process of each open page.
export { Beam } from "beam.com";

const beam = serve(app);

export default {
  fetch(request, env, ctx) {
    return beam.fetch(request, env, ctx);
  },
};

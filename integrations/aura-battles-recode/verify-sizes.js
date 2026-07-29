// Fails if any generated module is close to Studio's 200,000-char Script.Source
// limit. CEILING leaves room for roughly two more endpoints before a regroup is
// needed; when this fires, move an entry between groups in gen.js.
//
// With RuntimeOutput set the runtime is its own module and the endpoint modules
// are ~50KB each, so this has a lot of headroom now. It still matters: the
// runtime module itself is ~128KB and grows with the template.
const fs = require("fs");
const path = require("path");

const HARD_LIMIT = 200000;
const CEILING = 192000;

let worst = 0;
let failed = false;
const split = path.join(__dirname, "split");

for (const dir of fs.readdirSync(split)) {
  if (!/^g\d+$/.test(dir)) continue;
  for (const side of ["Client", "Server", "Runtime", "RuntimeClient"]) {
    const file = path.join(split, dir, "generated", `${side}.luau`);
    if (!fs.existsSync(file)) continue;
    const size = fs.statSync(file).size;
    worst = Math.max(worst, size);
    const state = size > HARD_LIMIT ? "REJECTED BY STUDIO" : size > CEILING ? "OVER CEILING" : "ok";
    if (state !== "ok") failed = true;
    console.log(`${dir}/${side}: ${size.toLocaleString()} ${state === "ok" ? "" : "<-- " + state}`);
  }
}

console.log(`\nlargest: ${worst.toLocaleString()} / ceiling ${CEILING.toLocaleString()} / Studio limit ${HARD_LIMIT.toLocaleString()}`);
if (failed) {
  console.error("\nFAIL: rebalance GROUPS in gen.js");
  process.exit(1);
}
console.log("PASS");

const fs = require("fs");
const path = require("path");

const HARD_LIMIT = 200000;
const CEILING = 192000;
let failed = false;
let largest = { file: "", bytes: 0 };

for (let group = 1; group <= 5; group += 1) {
  const generated = path.join(__dirname, "split", `g${group}`, "generated");
  for (const name of ["Client.luau", "Server.luau", "Runtime.luau", "RuntimeClient.luau", "Types.luau"]) {
    const file = path.join(generated, name);
    if (!fs.existsSync(file)) continue;
    const bytes = fs.statSync(file).size;
    if (bytes > largest.bytes) largest = { file: `g${group}/${name}`, bytes };
    const state = bytes > HARD_LIMIT ? "REJECTED" : bytes > CEILING ? "OVER_CEILING" : "ok";
    if (state !== "ok") failed = true;
    console.log(`${`g${group}/${name}`.padEnd(25)} ${String(bytes).padStart(8)} ${state}`);
  }
}

console.log(`largest ${largest.file}: ${largest.bytes} bytes; ceiling ${CEILING}; Studio hard limit ${HARD_LIMIT}`);
if (failed) process.exit(1);


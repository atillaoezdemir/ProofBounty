import { runArbitrationDemo } from "./lib/arbitrationDemo.js";
const result = await runArbitrationDemo();
console.log(JSON.stringify(result, (_, value) => typeof value === "bigint" ? value.toString() : value, 2));

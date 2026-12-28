// Exercise the same files with the pinned tinyglobby implementation and Zig.
const fs = require("node:fs")
const path = require("node:path")
const { globSync } = require(process.argv[2])
const cwd = ".zig-cache/tiny-fixtures"
fs.mkdirSync(cwd, { recursive: true })
const roots = [
  "packages/a", "packages/b", "packages/skip", "packages/skip/child",
  "packages/a/nested", "packages/.secret", "packages/a/bower_components/bad",
  "packages/node_modules/bad", "node_modules/skip", "apps/site", "apps/dashboard",
  "packages/smithers/flows/core", "packages/smithers/agent/harness",
  "!packages/keep", "!packages/skip", ".smithers/flows", "packages/1",
  "packages/é", "packages/😀", "evals/agent"
]
for (const name of ["package.json", ".hidden", "README.md", ...roots.flatMap(root =>
  ["package.json", "src/index.ts", "src/.config", "lib/file.js"].map(file => root + "/" + file)
)]) {
  fs.mkdirSync(path.dirname(path.join(cwd, name)), { recursive: true })
  fs.writeFileSync(path.join(cwd, name), "")
}

const workspace = [
  "packages/*", "packages/smithers/*", "packages/smithers/agent/*",
  "packages/smithers/agent/harness/benchmarks/*", "packages/smithers/build/*",
  "packages/smithers/flows/*", "packages/smithers/ui/*", ".smithers/flows",
  ".smithers/flows/coding", ".smithers/flows/review",
  ".smithers/flows/review/seeded-bugs", "apps/*", "evals/*"
].map(p => p + "/package.json")
const cases = []
const dependencies = ["**/node_modules/**", "**/bower_components/**"]
for (const patterns of [
  workspace, [], ["!packages/a/**"], ["*.md"], ["**/*"], ["**/*.ts"],
  ["**/package.json"], ["packages/*/package.json"], ["**/.config"],
  ["packages/a/**", "packages/*/package.json", "packages/a/**"],
  ["!packages/skip/**", "packages/**/package.json"],
  ["packages/**/package.json", "!packages/skip/package.json"],
  ["./package.json", "./apps/*/package.json"], ["{apps,evals}/*/package.json"],
  ["packages/[ab]/**"], ["\\!packages/**/package.json", "!\\!packages/skip/package.json"],
  ["apps/*/package.json", "!apps/site", "apps/site/package.json"],
  [".smithers/flows/*", "packages/.secret/*"], ["packages/é/**", "packages/😀/**"],
  ["packages/*/src/*.ts", "packages/*/lib/*.js"],
  ["packages/!(skip)/package.json"], ["{packages,!packages}/**/package.json", "!\\!packages/skip/package.json"]
]) for (const ignore of [[], dependencies, [...dependencies, "packages/a", "apps/**/src/**"]]) {
  for (const dot of [false, true]) {
    const files = globSync(patterns, { cwd, dot, ignore, expandDirectories: false })
    files.sort((a,b) => Buffer.compare(Buffer.from(a), Buffer.from(b)))
    cases.push({ patterns, ignore, dot, files })
  }
}
fs.writeFileSync("test/vectors.json", JSON.stringify(cases))
console.log(cases.length, "selection cases on", roots.length * 4 + 3, "files")

'use strict';

// Run from the repository root: node tests/release-notes.test.js
const assert = require('assert');
const {
  formatReleaseNotes,
  decorateTitle,
  cleanPullRequestRefs,
  loadTestTokens,
  compareVersions
} = require('../src/release-notes.js');

const PR = n => `[#${n}](https://github.com/o/r/pull/${n})`;
const COMMIT = '([Nicolas Baumann](https://github.com/o/r/commit/30fd4597a574a8a1edd34691e11f940d140986bb))';

const tests = [];
const test = (name, fn) => tests.push({ name, fn });

test('every upstream category receives an icon', () => {
  const expected = {
    'Breaking Changes': '💥', Features: '✨', 'Bug Fixes': '🐞', Documentation: '📚', Styles: '🎨',
    'Code Refactoring': '♻️', 'Performance Improvements': '⚡', Tests: '🧪', Builds: '🏗️',
    'Continuous Integration': '👷', Chores: '🧹', Reverts: '⏪'
  };
  Object.keys(expected).forEach(title => {
    assert.strictEqual(decorateTitle(title), `${expected[title]} ${title}`);
  });
});

test('an unknown category receives the default icon and a decorated one is left alone', () => {
  assert.strictEqual(decorateTitle('Something else'), '🔖 Something else');
  assert.strictEqual(decorateTitle('🚀 Launch'), '🚀 Launch');
  assert.strictEqual(decorateTitle('⚙️ Runtime dependencies'), '⚙️ Runtime dependencies');
});

test('upstream sections are preserved and decorated', async () => {
  const out = await formatReleaseNotes(
    `## Code Refactoring\n- sort in a form (#236) ${PR(236)} ${COMMIT}\n\n## Continuous Integration\n- set up JDK 8 (#237) ${PR(237)} ${COMMIT}\n`);
  assert.ok(out.includes(`## ♻️ Code Refactoring\n- sort in a form ${PR(236)} ${COMMIT}`), out);
  assert.ok(out.includes(`## 👷 Continuous Integration\n- set up JDK 8 ${PR(237)} ${COMMIT}`), out);
});

test('upstream sections are kept as they are, nested headings included', async () => {
  const out = await formatReleaseNotes('## Continuous Integration\n### Workflows\n* **release:** adjust publishing sequence (developer)\n');
  assert.strictEqual(out, '## 👷 Continuous Integration\n### Workflows\n* **release:** adjust publishing sequence (developer)');
});

test('commits are classified only under "## Commits"', async () => {
  const out = await formatReleaseNotes('## Chores\n* maintenance: Add new workflow (#20) (developer)\n\n## Commits\n- abcdef1: Fix startup failure (developer)\n\n## Documentation\n* guide: update installation instructions (#21) (developer)\n');
  assert.ok(out.includes('## 🧹 Chores\n* maintenance: Add new workflow (#20) (developer)'), out);
  assert.ok(out.includes('## 📚 Documentation\n* guide: update installation instructions (#21) (developer)'), out);
  assert.ok(out.includes('## 🐞 Bug fixes\n- abcdef1: Fix startup failure (developer)'), out);
  assert.ok(!out.includes('## Commits'), out);
  assert.ok(!out.includes('Features & highlights'), out);
});

test('a classified commit joins the upstream section of the same kind', async () => {
  const out = await formatReleaseNotes('## Bug Fixes\n- handle null (developer)\n\n## Commits\n- abc1234: Fix cache invalidation (developer)\n');
  assert.strictEqual(out, '## 🐞 Bug Fixes\n- handle null (developer)\n- abc1234: Fix cache invalidation (developer)');
});

test('a plain list of commits is accepted', async () => {
  const out = await formatReleaseNotes('- abc1234: Fix cache invalidation (developer)\n- def5678: Update README.md (developer)\n');
  assert.ok(out.includes('## 🐞 Bug fixes\n- abc1234: Fix cache invalidation (developer)'), out);
  assert.ok(out.includes('## 📚 Documentation\n- def5678: Update README.md (developer)'), out);
});

test('maven release, version update and merge commits are dropped', async () => {
  const out = await formatReleaseNotes('## Commits\n- abc1234: [maven-release-plugin] prepare release 1.0 (bot)\n- abc1235: [update version] 1.1 (bot)\n- abc1236: Merge branch x (dev)\n- abc1237: Fix a bug (dev)\n');
  assert.strictEqual(out, '## 🐞 Bug fixes\n- abc1237: Fix a bug (dev)');
});

test('a pull request is linked once', () => {
  const link = PR(252);
  assert.strictEqual(
    cleanPullRequestRefs(`- a22d72b: Bump reporter (#252) (Nicolas Baumann) ${link}  ${link}`),
    `- a22d72b: Bump reporter (Nicolas Baumann) ${link}`);
  assert.strictEqual(
    cleanPullRequestRefs(`- Bump reporter (${link}) (Nicolas Baumann) ${link} ${link}`),
    `- Bump reporter ${link} (Nicolas Baumann)`);
  assert.strictEqual(cleanPullRequestRefs('- a (#1) (#1) (dev)'), '- a (#1) (dev)');
  assert.strictEqual(
    cleanPullRequestRefs(`- a (dev) ${PR(1)},${PR(2)}`), `- a (dev) ${PR(1)} ${PR(2)}`);
});

test('a duplicated pull request link of a raw dependency commit is written once', async () => {
  const out = await formatReleaseNotes(
    `## Commits\n- a22d72b: Bump SonarCloud issues reporter to the tested revision (#252) (Nicolas Baumann) ${PR(252)}\n`);
  assert.strictEqual(out.split(PR(252)).length - 1, 1, out);
  assert.ok(!out.includes('(#252)'), out);
});

test('dependency bumps of the same artifact are merged', async () => {
  const out = await formatReleaseNotes([
    '## Commits',
    `- 1111111: Bump org.apache.bcel:bcel from 6.9.0 to 6.10.0 (dependabot[bot]) ${PR(1)}`,
    `- 2222222: Bump org.apache.bcel:bcel from 6.10.0 to 6.14.0 (dependabot[bot]) ${PR(2)}`,
    `- 3333333: Bump org.codehaus.mojo:build-helper-maven-plugin from 3.8.0 to 3.9.0 (dependabot[bot]) ${PR(3)}`,
    `- 4444444: Bump actions/upload-artifact from 4 to 7 (dependabot[bot]) ${PR(4)}`
  ].join('\n'));
  assert.ok(out.includes(`## 📦 Dependencies\n### ⚙️ Runtime dependencies\n- 1111111: Bump org.apache.bcel:bcel from 6.9.0 to 6.14.0  (also: 2222222)  ${PR(1)} ${PR(2)}`), out);
  assert.ok(out.includes(`### 🔧 Maven plugins\n- 3333333: Bump org.codehaus.mojo:build-helper-maven-plugin from 3.8.0 to 3.9.0  ${PR(3)}`), out);
  assert.ok(out.includes(`### 🪄 Github actions & workflow\n- 4444444: Bump actions/upload-artifact from 4 to 7  ${PR(4)}`), out);
});

test('missing versions are resolved from the pull request title', async () => {
  const out = await formatReleaseNotes(`## Commits\n- 1111111: Bump org.example:lib (dependabot[bot]) ${PR(9)}\n`, {
    fetchPullRequestTitle: async url => (url.endsWith('/9') ? 'Bump org.example:lib from 1.0 to 1.1' : null)
  });
  assert.ok(out.includes(`- 1111111: Bump org.example:lib from 1.0 to 1.1  ${PR(9)}`), out);
});

test('an unresolved bump is kept as it is', async () => {
  const out = await formatReleaseNotes(`## Commits\n- 1111111: Bump org.example:lib (dependabot[bot]) ${PR(9)}\n`, {
    fetchPullRequestTitle: async () => null
  });
  assert.ok(out.includes(`- 1111111: Bump org.example:lib (dependabot[bot]) ${PR(9)}`), out);
});

test('test dependencies of the pom.xml are recognized', async () => {
  const pom = `<project><dependencies>
    <dependency><groupId>org.apache.kafka</groupId><artifactId>kafka-clients</artifactId><version>1</version><scope>test</scope></dependency>
    <dependency><groupId>org.x</groupId><artifactId>y</artifactId><version>\${y.version}</version><scope>test</scope></dependency>
    <dependency><groupId>org.runtime</groupId><artifactId>z</artifactId></dependency>
  </dependencies><build><plugins><plugin><dependencies><dependency><groupId>p</groupId><artifactId>q</artifactId><scope>test</scope></dependency></dependencies></plugin></plugins></build></project>`;
  const tokens = loadTestTokens(pom);
  assert.deepStrictEqual(Array.from(tokens).sort(), ['org.apache.kafka:kafka-clients', 'org.x:y', 'y.version']);
  const out = await formatReleaseNotes([
    '## Commits',
    '- 1111111: Bump org.apache.kafka:kafka-clients from 1 to 2 (dependabot[bot])',
    '- 2222222: Bump y.version from 1 to 2 (dependabot[bot])',
    '- 3333333: Bump org.runtime:z from 1 to 2 (dependabot[bot])'
  ].join('\n'), { testTokens: tokens });
  assert.ok(out.includes('### 🧪 Test dependencies\n- 1111111: Bump org.apache.kafka:kafka-clients from 1 to 2\n- 2222222: Bump y.version from 1 to 2'), out);
  assert.ok(out.includes('### ⚙️ Runtime dependencies\n- 3333333: Bump org.runtime:z from 1 to 2'), out);
});

test('commits are classified into Build & Packaging and the other buckets', async () => {
  const out = await formatReleaseNotes([
    '## Commits',
    '- aaaaaaa: Add Dependabot auto-merge (dev)',
    '- bbbbbbb: Update release.yml (dev)',
    '- ccccccc: Add build.sh (dev)',
    '- ddddddd: Introduce a new feature (dev)',
    '- eeeeeee: Tweak the layout (dev)',
    '- fffffff: Rename things (dev)'
  ].join('\n'));
  assert.ok(out.includes('## 🏗️ Build & Packaging\n- aaaaaaa: Add Dependabot auto-merge (dev)\n\n### 📜 yaml files\n- bbbbbbb: Update release.yml (dev)\n\n### 🧰 scripts\n- ccccccc: Add build.sh (dev)'), out);
  assert.ok(out.includes('## ✨ Features & highlights\n- ddddddd: Introduce a new feature (dev)'), out);
  assert.ok(out.includes('## 🧩 Improvements\n- eeeeeee: Tweak the layout (dev)'), out);
  assert.ok(out.includes('## 🧹 Chores & Maintenance\n- fffffff: Rename things (dev)'), out);
});

test('versions compare numerically', () => {
  assert.ok(compareVersions('6.9.0', '6.14.0') < 0);
  assert.ok(compareVersions('1.0', '1.0.1') < 0);
  assert.ok(compareVersions('1.0', '1.0-beta') > 0);
  assert.strictEqual(compareVersions('1.0', '1.0'), 0);
});

(async () => {
  let failed = 0;
  for (const t of tests) {
    try {
      await t.fn();
      console.log(`ok - ${t.name}`);
    } catch (e) {
      failed++;
      console.log(`not ok - ${t.name}\n${e && e.stack ? e.stack : e}
${e && e.message}`);
    }
  }
  if (failed > 0) process.exitCode = 1;
  else console.log('Release notes tests passed.');
})();

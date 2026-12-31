import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { randomBytes } from 'node:crypto';
import { execFileSync } from 'node:child_process';

function bundle(report) {
  return JSON.parse(execFileSync('go', ['run', './tools', '--bundle'], {
    cwd:new URL('../',import.meta.url), input:JSON.stringify(report), encoding:'utf8',
  }));
}

// Exercise the same decoder and renderer as the offline file and Pages.
const page = readFileSync(new URL('../web/index.html',import.meta.url),'utf8');
async function render(html,hash='') {
  const elements = {};
  const document = {querySelector(key) { return elements[key] ??= {}; }};
  const script = html.match(/<script>([\s\S]+?)<\/script>/)[1];
  const execute = new Function('document','window','location',script.replace(/\nload\(\);\s*$/, '\nreturn load();'));
  await execute(document,{addEventListener(){}},{hash});
  return Object.fromEntries(Object.entries(elements).map(([key,element])=>[key,element.innerHTML]));
}

const file = 'src/loans.blood';
const symbol = 'library.renew';
const patch = `diff --git a/${file} b/${file}
--- a/${file}
+++ b/${file}
@@ -4,3 +4,3 @@
 pub fn renew() {
-    return false
+    return allowed()
 }
@@ -16 +16 @@
-old
+<script>alert("unsafe")</script>
`;
const example = {name:'RESERVED',title:'A reader reserved the copy',feature:'loans',given:'One copy is on loan.',
  when:'The borrower asks for an extension.',then:'The library refuses the renewal.',causes:[symbol],
  matches:['LIMIT'],effects:['Another reader is waiting.']};
const source = {label:'Desk recorder',test:'TestRenew',directory:'desk',count:1,passed:true};
const measurement = {observer:'desk',scenario:'RESERVED',label:'Loan',want:'Refused',observed:'Refused',status:'matched',assumptions:[]};
const report = {
  accepted:true, pr:5, head:'abcd1234', base:'00000000', run:42, prTitle:'Check <reservations> & renewals',
  diffs:[{path:'<notes>',add:'1',del:'0',patch:'@@ -0,0 +1 @@\n+text\n'},{path:file,add:'2',del:'2',patch}],
  behavior:{before:['The library checked the loan limit.'],now:['The library also checks reservations.']},
  symbols:{[symbol]:{file,calls:['library.allowed']},'library.allowed':{file,calls:[symbol]}},
  entries:{RESERVED:symbol,LIMIT:'library.allowed'},
  change:{intent:'Respect the queue.',scenarios:[{name:'RESERVED',status:'unchanged'}]},
  scenarios:[example],evidence:{sources:{desk:source},measurements:[measurement]},
  checks:{head_with_head:true,head_with_base:true,base_with_head:false},
};
const view = data=>render(bundle({...report,...data}).html);

test('the PR link and offline copy explain the change and risk before any code',async ()=>{
  const {html,fragment} = bundle(report);
  const offline = await render(html);
  assert.deepEqual(await render(page,'#'+fragment),offline);
  assert.match(offline['#heading'],/Check &lt;reservations&gt; &amp; renewals.*Pull request #5.*Local checks passed/s);
  assert.match(offline['#overview'],/Respect the queue.*Before.*checked the loan limit.*Now.*also checks reservations/s);
  assert.doesNotMatch(offline['#overview'],/<code>|library\.|<pre>|GitHub diff/);
  const thread = offline['#thread'];
  assert.match(thread,/A reader reserved.*refuses the renewal.*Another reader is waiting.*Desk recorder test details.*Passed.*<dt>Loan<\/dt>.*Refused.*TestRenew.*RESERVED.*desk/s);
  assert.doesNotMatch(thread.split('<details')[0],/<code>|<pre>|src\/|TestRenew/);
  assert.doesNotMatch(Object.values(offline).join(''),/<details[^>]* open/);
  assert.match(offline['#files'],/Filter files.*&lt;notes&gt;.*src\/loans.*<i>5<\/i><i><\/i>-    return false.*<i><\/i><i>5<\/i>\+    return allowed.*@@ -16.*&lt;script&gt;/s);
  assert.equal(thread.match(/Another reader is waiting/g).length,1);
  assert.doesNotMatch(thread,/<script>|Scenarios|All constraints|Verification|Parameters|Given|When|Then|<aside/);
  assert.doesNotMatch(page,/grid-template-columns|data-filter/);
  assert.ok(!html.includes('alert("unsafe")') && !page.includes(fragment));
});

test('expanded details separate observations from reproduction and code without repeating the outcome',async ()=>{
  const thread = (await view({}))['#thread'];
  assert.equal(thread.split(example.then).length,2);
  const [steps,tools] = thread.split('<div class="tools">');
  assert.match(steps,/<h4>Context<\/h4>.*One copy.*<h4>Event<\/h4>.*extension.*<h4>Observed<\/h4>.*<dt>Loan<\/dt>.*Refused/s);
  assert.doesNotMatch(steps,/<pre>|TestRenew|go test|<h4>Expected result/);
  assert.match(tools,/<details[^>]*><summary>.*Reproduce test<\/summary>.*go test.*<details[^>]*><summary>.*Related code<\/summary>.*View code/s);
  const other = await view({change:undefined});
  assert.match(other['#thread'],/Other checks.*Expected result.*The library refuses the renewal/s);
});

test('the conversation opens first and check and diff counts come from the report',async ()=>{
  const result = await view({});
  assert.match(result['#tabs'],/aria-controls="conversation" aria-selected="true".*Conversation.*Checks<span class="count">3.*Files changed<span class="count">2.*\+3<.*−2</s);
  for (const id of ['checks','files']) assert.match(page,new RegExp(`id="${id}" role="tabpanel"[^>]* hidden`));
  assert.match(result['#checks'],/New code with current tests.*Desk recorder.*Previous code with current tests \(for reference\): failed/s);
  assert.match(result['#rail'],/data-jump="case-RESERVED"/);
  assert.match(result['#thread'],/id="case-RESERVED"/);
  assert.doesNotMatch(result['#rail'],/Previous code|<pre>|<code>/);
  const empty = await view({diffs:[]});
  assert.match(empty['#files'],/No Git changes/);
  assert.doesNotMatch(empty['#tabs'],/class="stats"/);
});

test('the fragment overrides the embedded revision and invalid reports fail closed',async ()=>{
  const {html} = bundle({...report,prTitle:'Older title'});
  const result = await render(html,'#'+bundle(report).fragment);
  assert.doesNotMatch(result['#heading'],/Older title/);
  assert.match((await render(html,'#v1.bad')).main,/Cannot open/);
  assert.match((await render(page)).main,/Cannot open/);
});

test('a large patch still opens offline',async ()=>{
  const {html,fragment} = bundle({...report,diffs:[{path:file,add:1,del:0,patch:'@@ -0,0 +1 @@\n+'+randomBytes(20000).toString('hex')}]});
  assert.equal(fragment,'');
  assert.match((await render(html))['#files'],/@@ -0,0/);
});

test('incomplete comparisons keep the diff optional, without a test verdict',async ()=>{
  const result = await view({incomplete:true});
  assert.match(result['#heading'],/Review incomplete/);
  assert.doesNotMatch(result['#tabs'],/tab-checks/);
  assert.equal(result['#checks'],'');
  assert.match(result['#files'],/class="file".*\+text/s);
  assert.doesNotMatch(result['#files'],/Desk recorder| open>/);
  assert.equal(result['#thread'],'');
});

test('old count-only reports identify missing patches and binary files',async ()=>{
  const result = await view({diffs:undefined,files:[['<file>','-','-']]});
  assert.match(result['#files'],/&lt;file&gt;.*Binary.*only includes line counts/s);
  assert.doesNotMatch(result['#tabs'],/NaN/);
});

test('local source is escaped and recursive calls terminate; published code links to the revision',async ()=>{
  const local = await view({workingTree:true,localSources:{[symbol]:'fn renew() { allowed() }','library.allowed':'a < b'}});
  assert.match(local['#heading'],/Working tree/);
  assert.match(local['#thread'],/View code.*fn renew.*a &lt; b/s);
  assert.doesNotMatch(local['#thread'],/\/blob\//);
  assert.match((await view({}))['#thread'],/\/blob\/abcd1234\/src\/loans.blood/);
});

test('removed tests retain the prior expectation and previous code',async ()=>{
  const result = await view({accepted:false,scenarios:[],entries:{},previousCode:report,removedExamples:[example],
    alerts:['BLOCK: removed <test>']});
  assert.match(result['#heading'],/Review blocked/);
  assert.match(result['#overview'],/removed &lt;test&gt;/);
  assert.match(result['#thread'],/Removed test case.*Previously expected.*refuses.*Previous code.*\/blob\/00000000/s);
});

test('a missing result, a skipped run and a failed test stay distinct',async ()=>{
  for (const [status,message] of [['missing',/no result recorded/i],['not_run',/test not run/i],['test_failed',/The test failed/]]) {
    const row = {...measurement,status,observed:status==='test_failed'?'Refused':undefined};
    const result = await view({evidence:{sources:{desk:source},measurements:[row]}});
    assert.match(result['#thread'],message);
    assert.doesNotMatch(result['#thread'],/undefined/);
    if (status!=='not_run') assert.match(result['#heading'],/Review blocked/);
  }
});

test('mismatches and their risks are visible without opening test details',async ()=>{
  const row = {...measurement,status:'mismatch',observed:'Renewed <twice>',assumptions:['queue']};
  const result = await view({change:undefined,context:{assumptions:{queue:{risk:'A reader loses their place.'}}},
    evidence:{sources:{desk:source},measurements:[row]}});
  assert.match(result['#thread'],/Expected: Refused\. Observed: Renewed &lt;twice&gt;.*A reader loses their place.*Desk recorder test details.*Failed.*<dt>Loan<\/dt>.*Renewed &lt;twice&gt;.*Expected: Refused/s);
  assert.match(result['#heading'],/Review blocked/);
});

test('the example text distinguishes a changed input from a changed expectation',async ()=>{
  const scenario = {...example,before:{given:example.given,then:'Previously allowed.'}};
  const result = await view({evidence:undefined,scenarios:[scenario]});
  assert.match(result['#thread'],/A reader.*Before.*Previously allowed.*Now.*The library refuses.*Example details.*Setup: the value changed.*No separate test result/s);
  assert.doesNotMatch(result['#thread'],/proxy|standby|TCP|LOST_PAYMENT/);
});

test('a change to a dependency explains a measured difference, even without an expectation',async ()=>{
  const row = {subject:'extend',source:'library.extend',values:{reserved:true},from:false,to:true,
    text:'Reserved copy: refused → allowed',matches:[],dependencies:[symbol],violates:[],violatesPrevious:[]};
  const result = await view({resultChanges:[row],coverage:[{subject:'extend',covered:0,observed:1,previous:{covered:1,observed:1}}],
    samples:[{subject:'extend',values:row.values,result:true}]});
  assert.match(result['#thread'],/Reserved copy: refused → allowed.*No expected result/s);
  assert.match(result['#checks'],/1 of 1 → 0 of 1.*<th>Reserved<\/th><th>Result<\/th>.*<td>Yes<\/td><td>Yes<\/td>/s);
  const conflict = await view({resultChanges:[{...row,from:true,text:'Reserved copy: allowed → allowed',violates:['LIMIT']}]});
  assert.match(conflict['#thread'],/Same result, changed expectation.*conflicts with the expected behavior/s);
});

test('a new test alone does not imply that behavior changed',async ()=>{
  const result = await view({behavior:{before:[],now:[]},change:undefined,scenarios:[{...example,added:true}],
    coverage:[{subject:'renew',observed:1,covered:1}]});
  assert.doesNotMatch(result['#overview'],/Before|Now|loan limit/);
  assert.match(result['#thread'],/results stayed the same.*<summary>Other checks.*Desk recorder test/s);
});

test('changed expectations keep exact inputs, prior wording and unchecked assumptions',async ()=>{
  const shape = {subject:'renew',input:'Reader',expect:false};
  const result = await view({constraintChanges:[{name:'LIMIT',from:shape,to:shape,
    removedInputs:[{count:0},{count:3,category:'<student>'}],addedInputs:[{count:4}]}],
    contextChanges:[{name:'LIMIT',changes:[{field:'effect',from:'Old',to:'A < B'}]}],
    brief:{unverified:['ready']},context:{assumptions:{ready:{statement:'The queue is current.'}}}});
  assert.match(result['#checks'],/renew\(Reader\) → false.*Inputs no longer checked.*<td>0<\/td>.*Absent.*&lt;student&gt;.*New inputs checked.*<td>4<\/td>/s);
  assert.match(result['#checks'],/<del>Old<\/del> A &lt; B.*The queue is current/s);
});

test('a timeout edit keeps the unchanged budget visible without the code',async ()=>{
  const before = {file,label:'Timeout',value:250,unit:'ms'};
  const result = await view({prTitle:undefined,parameterChanges:[{symbol,from:before,to:{...before,value:375},
    related:[{text:'Budget: 1000 ms (unchanged)'}]}]});
  assert.match(result['#heading'],/<h1>Timeout <a /);
  assert.match(result['#thread'],/Timeout: 250 ms → 375 ms.*Budget: 1000 ms \(unchanged\)/s);
});

async function fixture(path) {
  const copy = readFileSync(path,'utf8');
  const result = await render(copy);
  assert.ok(!result.main,'standalone fixture must decode');
  return result;
}

if (process.env.PASSING_REPORT) test('TCP fixture: timeout and shared budget precede the optional code',async ()=>{
  const result = await fixture(process.env.PASSING_REPORT);
  assert.match(result['#heading'],/<h1>Increase the connection timeout .*Local checks passed/s);
  assert.match(result['#thread'],/Connection timeout: 250 ms → 375 ms.*Shared request budget: 1000 ms \(unchanged\)/s);
  assert.match(result['#files'],/src\/limits.blood.*-pub const CONNECT_LIMIT_MS: u64 = 250.*\+pub const CONNECT_LIMIT_MS: u64 = 375/s);
});

if (process.env.BLOCKED_REPORT) test('TCP fixture: show both recipients at the changed relay',async ()=>{
  const result = await fixture(process.env.BLOCKED_REPORT);
  assert.match(result['#heading'],/Review blocked/);
  assert.match(result['#thread'],/Expected: Primary only\. Observed: Primary → standby.*apply the same change twice.*Loopback TCP test details.*Reproduce test.*TestTCP\/LOST_PAYMENT.*Related code.*pub fn after_failure.*pub fn should_retry/s);
  assert.match(result['#files'],/tcp\/src\/main.blood.*attempt.possibly_sent = request.idempotent/s);
});

if (process.env.RETRY_REPORT) test('predicate fixture: explain a retry regression without source code',async ()=>{
  const result = await fixture(process.env.RETRY_REPORT);
  assert.match(result['#heading'],/Review blocked/);
  assert.match(result['#thread'],/Before.*Retry refused.*Now.*Retry allowed.*apply the same change twice/s);
  assert.match(result['#files'],/src\/policy.blood.*a.body_available &amp;&amp; true/s);
  assert.match(result['#checks'],/should_retry.*32 of 32.*<th>Possibly sent<\/th>/s);
});

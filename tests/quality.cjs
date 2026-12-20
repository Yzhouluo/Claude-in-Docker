const adapt=require("../remote/gateway/adaptive.js");
const assert=require("node:assert/strict");
let s={mode:"auto",rates:[24,30,45,60,90],level:4,good:0,bad:0};
let ok={active:true,fps:90,p95:13,drops:.001},bad={...ok,fps:64,p95:31,drops:.055};
for(let i=0;i<20;i++) assert(!adapt(s,{...bad,active:false}));
for(let i=0;i<20;i++) assert(!adapt(s,{...bad,fps:1}));
for(let i=0;i<20;i++) assert(!adapt(s,{...bad,drops:NaN}));
for(let i=0;i<20;i++){assert(!adapt(s,bad));assert(!adapt(s,ok))}
for(let i=0;i<2;i++)assert(!adapt(s,bad));
assert(adapt(s,bad));assert.equal(s.rates[s.level],60);
for(let i=0;i<5;i++)assert(!adapt(s,{...ok,fps:60,p95:18}));
assert(adapt(s,{...ok,fps:60,p95:18}));assert.equal(s.rates[s.level],90);
for(let i=0;i<20;i++)adapt(s,bad);
assert.equal(s.rates[s.level],24);
s.mode="manual";for(let i=0;i<20;i++)assert(!adapt(s,ok));
console.log("Adaptive policy tests passed (idle, hidden, missing metrics, hysteresis, bounds, manual)")

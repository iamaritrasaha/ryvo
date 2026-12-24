/* --- june_nlu.js --- */
((G)=>{
"use strict";
const DEF=["Light","Fan","Spare 3","Spare 4","Spare 5","Spare 6","Spare 7","Spare 8"],ALL=[0,1,2,3,4,5,6,7];
const MON="January February March April May June July August September October November December".split(" ");
const DAY="Sunday Monday Tuesday Wednesday Thursday Friday Saturday".split(" ");
const ORD="first second third fourth fifth sixth seventh eighth".split(" "),OS="1st 2nd 3rd 4th 5th 6th 7th 8th".split(" "),NW="one two three four five six seven eight".split(" ");
const NUM={};NW.forEach((w,i)=>NUM[w]=NUM[ORD[i]]=NUM[OS[i]]=i+1);
const D={a:1,an:1};"one:1,two:2,three:3,four:4,five:5,six:6,seven:7,eight:8,nine:9,ten:10,eleven:11,twelve:12,fifteen:15,twenty:20,thirty:30,forty:40,fifty:50,sixty:60,ninety:90".split(",").forEach(p=>{p=p.split(":");D[p[0]]=+p[1]});
const TY={won:1,to:2,too:2,tree:3,free:3,for:4,ate:8};
const SW="(?:relays?|switch(?:es)?|channels?|sockets?|outlets?|plugs?)",U="(?:hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s)";
const DT=`(?:\\d+(?:\\.\\d+)?|${Object.keys(D).join("|")})`,DB=`(?:(?:one|1|an) and a half ${U}|an? ${U} and a half|(?:a )?(?:half|quarter) (?:of )?(?:an? )?(?:hour|hr|minute|min)|${DT} ?${U}(?: ?(?:,|and)? ?${DT} ?${U})*)`;
const NA=[...NW,...ORD,...OS].join("|"),R=(s,f)=>new RegExp(s,f);
const R_RNG=R(`\\b${SW} (\\d+) ?(?:to|through|-) ?(\\d+)\\b`,"g");
const R_TYP=R(`\\b${SW} (won|to|too|tree|free|for|ate)\\b(?! (?:on|off|be|the|me|now|later|bed|work)\\b)(?! ${DT} ?${U}\\b)`,"g");
const R_ORD=R(`\\b(${ORD.join("|")}|${OS.join("|")}) ${SW}\\b`,"g");
const R_LST=R(`\\b${SW} ((?:\\d+|${NA})(?: ?(?:,|and|&| ) ?(?:\\d+|${NA}))*)`,"g");
const R_ALL=R(`\\b(?:everything|all (?:of them|(?:8|eight)(?: ${SW})?|(?:the )?${SW}|on|off)|every (?:relay|switch|channel|socket|outlet|plug)|whole room)\\b`);
const R_DP=R(`^${DT} ?${U}(?:\\b|\\d|$)`),R_DT=R(`\\b(${DT}) ?(${U})(?=\\b|\\d|$)`,"g"),R_SD=R(`(\\d ?${U})(?=\\d)`,"gi");
const R_IN=R(`\\b(?:in|after) (${DB})`,"i"),R_FN=R(`(${DB}) from now\\b`,"i"),R_TM=R(`\\b(?:for |of )?(${DB})`,"i");
const R_LD=/\b(?:turn|switch|put|flip|toggle|kill|shut|power|set|check|show|tell|list|cancel|stop|clear|remove|delete|repeat|do|don'?t|do not|never|leave|keep|what|which|is|are|how|any|temp|humid|press|motion|mq-?2|gas|smoke|wi-?fi|signal|diag|status|timer|auto|manual|time|date|help|on|off|just|instead|only|good ?night|bedtime|leaving)\b/;
const R_NEG=/^not (?:the |my )?|\b(?:don'?t|do not|never|avoid|skip|no need to|(?:without|stop) turning|(?:would|can|could|will) you(?: mind)? not|please not)\b|\b(?:leave|keep) .+ (?:on|off|alone|be|running|as (?:it|they) (?:is|are))\b/;
const R_CAN=/^(?:no?|nope|nah|cancel|stop|never ?mind|forget it|don'?t|do not|abort|no thanks|wait no)$/;
const R_CFM=/^(?:y|yes|yeah|yep|yup|sure|ok|okay|confirm(?:ed)?|do it|go ahead|please do|proceed|set it|(?:yes|yeah|ok|okay) (?:please|do it|go ahead))$/;
const R_EX=/\b(?:except(?: for)?|but not|excluding|other than|apart from|besides)\b(.*)$/;
const OOR="Room 1 only has relays 1 through 8.",MQ="indicator only, not a safety alarm, and controls nothing",DC="degrees Celsius",UV="unavailable";
const V={
empty:"Listening.|Go ahead.|Ready.",greet:"Hi, how can I help?|Hello, what next?|Hey, ready.",
howru:"Doing well, thanks.|All good here.|Great, thanks.",tod:"Good {g}, how can I help?|{G}, need anything?|Good {g}, ready.",
thanks:"Welcome.|Happy to help.|Anytime.",canC:"Cancelled.|Left all as is.|Called off.",
exp:"Expired, ask again.|Timed out, nothing changed.|Too late, nothing changed.",
askOn:"Confirm all eight on?|All eight on? Say yes.|Yes to turn all on?",doneOn:"All eight on.|Turning all on.|Confirmed, all on.",
tAOnD:"All eight on in {d}.|Scheduled all on in {d}.|All on in {d}.",allOff:"Turning all off.|All off.|Everything off.",
sleep:"Good night, all off.|Sleep well, room off.|Night, all off.",leave:"See you, all off.|Safe trip, all off.|Room off.",
on:"Turned {n} on{e}.|Okay, {n} on{e}.|{n} is on{e}.",off:"Turned {n} off{e}.|Okay, {n} off{e}.|{n} is off{e}.",
tog:"Flipping {n} {w}.|Switching {n} {w}.|Toggling {n} {w}.",which:"Which switch to {v}?|Name a switch to {v}.|Which relay to {v}?",
negA:"Leaving all alone.|Touching nothing.|All stay as is.",neg1:"Leaving {n} alone.|Not touching {n}.|Keeping {n} as is.",
tSet:"Set {n} {a} in {d}{e}.|{n} {a} in {d}{e}.|Scheduled {n} {a} in {d}{e}.",tAOff:"All eight off in {d}.|All off in {d}.|Set all off in {d}.",
tCanA:"Cleared all timers.|All timers cancelled.|Removed all timers.",tCan1:"Cancelled {n} timer.|Stopped {n} timer.|Removed {n} timer.",
tNone:"No timers running.|Nothing scheduled.|No active timers.",time:"It is {t}.|Now {t}.|Time is {t}.",
date:"Today is {d}.|It is {d}.|Date is {d}.",temp:`Room {v} ${DC}.|Temp {v} ${DC}.|{v} ${DC}.`,
fb:"Try a switch, sensor, or timer.|Not sure what you mean.|Try light on or status."
};
const SIT=[
[/\b(?:good ?night|going to (?:sleep|bed)|bedtime|sleep time|i'?m sleepy)\b/,-1,"turn_off","sleep"],
[/\b(?:leaving the room|heading out|going out|i'?m leaving)\b/,-1,"turn_off","leave"],
[/\b(?:(?:dark|dim) in here|(?:too|so|really|very) dark|it(?:'s|s| is) dark|can'?t see|cannot see)\b/,0,"turn_on","on"],
[/\b(?:(?:too|so|really) bright|blinding)\b/,0,"turn_off","off"],
[/\b(?:(?:hot|warm) in here|(?:too|so|really) (?:hot|warm)|it(?:'s|s| is) (?:hot|warm)|stuffy|need air)\b/,1,"turn_on","on"],
[/\b(?:cold in here|(?:too|so|really) cold|it(?:'s|s| is) cold|chilly|freezing)\b/,1,"turn_off","off"]
];
const createMemory=()=>({lastRelays:[],lastAction:null,lastTimerRelays:[],pendingConfirm:null,lastVariant:{}});
const A=Array.isArray,isN=x=>typeof x==="number",uS=u=>u[0]==="h"?3600:u[0]==="m"?60:1,sp=n=>" ".repeat(n);
const cR=(a,lo,hi)=>A(a)?a.filter(i=>i>=lo&&i<=hi):[];
const cloneM=m=>({lastRelays:cR(m?.lastRelays,0,7),lastAction:typeof m?.lastAction==="string"?m.lastAction:null,lastTimerRelays:cR(m?.lastTimerRelays,1,9),pendingConfirm:m?.pendingConfirm?{...m.pendingConfirm}:null,lastVariant:{...m?.lastVariant}});
const pick=(m,k,v)=>{const a=V[k].split("|"),i=m.lastVariant[k]=((m.lastVariant[k]??-1)+1)%a.length;return v?a[i].replace(/\{(\w+)\}/g,(_,x)=>v[x]??""):a[i]};
const jn=l=>l.length<2?l[0]||"":l.length<3?`${l[0]} and ${l[1]}`:`${l.slice(0,-1).join(", ")} and ${l[l.length-1]}`;
const nof=(xs,ns)=>jn(xs.map(i=>ns[i])),trm=s=>s.replace(/^[,.;:!?\s]+|[,.;:!?\s]+$/g,"").trim();
const norm=s=>String(s??"").replace(/[\u2018\u2019]/g,"'").replace(/\s+/g," ").trim().toLowerCase();
const bme=(c,k,v,f)=>c.bmeConnected===false?`BME280 is not connected, cannot read ${k}.`:isN(v)?f(v):`${k} ${UV}.`;
const DF=[[/\b(?:one|1|an) and a half (hours?|hrs?|minutes?|mins?|seconds?|secs?)\b/g,(_,u)=>1.5*uS(u)],[/\ban? (hour|hr|minute|min|second|sec) and a half\b/g,(_,u)=>1.5*uS(u)],[/\b(?:a )?(half|quarter) (?:of )?(?:an? )?(hour|hr|minute|min)\b/g,(_,q,u)=>(q[0]==="h"?.5:.25)*uS(u)]];
function parseDuration(t){
let s=norm(t).replace(R_SD,"$1 "),tot=0,ok=0;if(!s)return null;
DF.forEach(([r,f])=>s=s.replace(r,(...a)=>(tot+=f(...a),ok=1," ")));R_DT.lastIndex=0;
for(let m;(m=R_DT.exec(s));){const v=D[m[1]]??parseFloat(m[1]);if(!isNaN(v)){tot+=v*uS(m[2]);ok=1}}
return ok?Math.max(1,Math.min(86400,Math.round(tot))):null;
}
function formatDuration(sec){
const n=Math.max(0,Math.round(+sec||0)),p=[];
[[(n/3600)|0,"hour"],[((n%3600)/60)|0,"minute"],[n%60,"second"]].forEach(([v,w],i)=>(v||(i===2&&!p.length))&&p.push(`${v} ${w}${v===1?"":"s"}`));
return jn(p);
}
function resB(t,ns){
let w=` ${t} `,xs=[],oor=0,ab=null;const by={};
ns.forEach((n,i)=>{const k=n.toLowerCase().trim();if(k&&!/^relay \d+$/.test(k))(by[k]=by[k]||[]).push(i)});
Object.keys(by).sort((a,b)=>b.length-a.length).forEach(k=>{const r=R(`\\b${k.replace(/[.*+?^${}()|[\]\\]/g,"\\$&")}\\b`,"g");for(let m;(m=r.exec(w));){by[k].length>1?ab={t:"n",n:ns[by[k][0]],c:by[k]}:xs.push(by[k][0]);w=w.slice(0,m.index)+sp(m[0].length)+w.slice(m.index+m[0].length);r.lastIndex=m.index+m[0].length}});
const sub=(r,f)=>w=w.replace(r,(z,...a)=>(f(...a),sp(z.length)));
sub(R_RNG,(a,b)=>a<1||a>8||b<1||b>8||+b<+a?oor=1:ALL.slice(a-1,+b).forEach(i=>xs.push(i)));
sub(R_TYP,d=>xs.push(TY[d]-1));sub(R_ORD,d=>xs.push(NUM[d]-1));
sub(R_LST,g=>g.split(/[\s,&]+|\band\b/).forEach(p=>{const d=/^\d+$/.test(p),v=d?+p:NUM[p]||0;v>0&&v<9?xs.push(v-1):d&&(oor=1)}));
sub(/\br(\d+)\b/g,n=>n>0&&n<9?xs.push(n-1):oor=1);
sub(/\b(?:lights?|lamps?|bulbs?|tube ?lights?)\b/g,()=>xs.push(0));
if(/\b(?:fans?|ceiling fans?)\b/.test(w))xs.push(1);
if(/\bspares?\b/.test(w)){const s=ns.map((n,i)=>/\bspare\b/i.test(n)?i:-1).filter(i=>i>=0);s.length>1?ab={t:"s",c:s}:s[0]>=0&&xs.push(s[0])}
return{xs:[...new Set(xs)],oor,ab};
}
function resT(t,ns){
const em=R_EX.exec(t),mn=em?t.slice(0,em.index):t;
let all=R_ALL.test(mn)||/\b(?:turn|switch|shut|power|kill|put) (?:all (?:on|off)|(?:on|off) all)\b/.test(mn),b=all?{xs:[...ALL],oor:0,ab:null}:resB(mn,ns),ex=[];
if(em){const e=resB(em[1],ns);if(e.ab)return{xs:[],ex:[],ab:e.ab};if(!e.xs.length)return{xs:[],ex:[],oor:e.oor,bad:1};ex=e.xs;b.xs=b.xs.filter(i=>!ex.includes(i));all=0}
return{xs:b.xs,ex,all:all||(b.xs.length===8&&!ex.length),oor:b.oor,ab:b.ab,pro:/\b(?:it|them|that|those|this|same)\b/.test(mn)};
}
function getAct(t){
if(/\b(?:toggle|flip)\b/.test(t)&&!/\bflip\b.*\b(?:on|off)\b/.test(t))return"toggle";
const bm=/\bback (on|off)\b/.exec(t);if(bm)return`turn_${bm[1]}`;
const on=/\b(?:enable|activate|start|on)\b/.test(t),off=/\b(?:kill|disable|deactivate|unplug|shut down|turn out|stop|off)\b/.test(t);
return on&&off?(t.lastIndexOf("off")>t.lastIndexOf("on")?"turn_off":"turn_on"):off?"turn_off":on?"turn_on":null;
}
function splitC(t){
const out=[],st=t.split(/ ?(?:;|\band then\b|\bthen\b|\balso\b|\bplus\b|\bbut\b(?! not\b)) ?/);
st.forEach((raw,si)=>{
const seg=trm(raw);if(!seg)return;const ps=[],r=/ ?(,|\band\b|\bor\b) ?/g;let last=0,m;
while((m=r.exec(seg))){const l=seg.slice(last,m.index).trim(),rt=seg.slice(m.index+m[0].length).trim(),d=m[1];if(!l||!rt||/^(?:except|but not|excluding)\b/.test(rt)||(R_DP.test(rt)&&parseDuration(l)!==null)||!R_LD.test(rt)||(d==="or"&&!/\b(?:is|are|turn|switch|check|set|cancel|stop|just|instead)\b/.test(rt)))continue;ps.push({t:trm(l),s:d});last=m.index+m[0].length}
const tl=trm(seg.slice(last));if(tl)ps.push({t:tl,s:si<st.length-1?"strong":""});
ps.forEach((p,j)=>j===0&&out.length&&!R_LD.test(p.t)?out[out.length-1].t+=` and ${p.t}`:out.push(p));
});return out;
}
function exDur(t){
t=t.replace(R_SD,"$1 ");
for(const r of[R_IN,R_FN,/\btimer|countdown\b/.test(t)?R_TM:null]){const m=r&&r.exec(t),s=m&&parseDuration(m[1]);if(s!==null&&m)return{sec:s,rest:(t.slice(0,m.index)+" "+t.slice(m.index+m[0].length)).replace(/ +/g," ").trim()}}
return null;
}
const askA=a=>a.t==="s"?`Which spare channel? ${jn(a.c.map(i=>`Spare ${i+1}`))}.`:`Multiple named ${a.n}. Which relay?`;
function process(rawText,ctx={}){
const ns=ALL.map(i=>String(ctx.names?.[i]??"").trim()||DEF[i]),rl=A(ctx.relays)&&ctx.relays.length===8?ctx.relays:Array(8).fill(null),tm=A(ctx.timers)?ctx.timers:[];
const now=ctx.now instanceof Date?ctx.now:new Date(isN(ctx.now)?ctx.now:Date.now()),ms=now.getTime(),mem=cloneM(ctx.memory);
let actions=[],rep=[],needsConfirmation=false,confirmLabel="";
const add=o=>actions.push(o),say=s=>rep.push(s),tNm=ch=>ch===9?"all switches":ns[ch-1],P=(k,v)=>say(pick(mem,k,v));
const sw=(i,a)=>add({type:"switch",idx:i,action:a}),aSw=a=>add({type:"all_switches",action:a}),tc=t=>add({type:"timer_cancel",target:t}),ts=(t,a,s)=>add({type:"timer_set",target:t,action:a,seconds:s});
const sL=(xs,a)=>{mem.lastRelays=[...xs];mem.lastAction=a},sT=xs=>mem.lastTimerRelays=xs,done=r=>({reply:r||rep.join(" "),actions,needsConfirmation,confirmLabel,memory:mem});
const askAll=(type,sec)=>{needsConfirmation=true;confirmLabel=sec?"Schedule all 8 on":"Turn all 8 on";mem.pendingConfirm={type,expiresAt:ms+60000,...(sec?{seconds:sec}:{})};return sec?`Confirm all eight on in ${formatDuration(sec)}?`:pick(mem,"askOn")};
const cl=norm(rawText);if(!cl)return done(pick(mem,"empty"));const hadQ=cl.includes("?");let st=trm(cl);
const wk0=st.replace(/^(?:(?:hey|hi|hello|ok|okay) )?june\b[,! ]*/,"");st=trm(wk0.replace(/, please$/,""));
if(mem.pendingConfirm){const p=mem.pendingConfirm;mem.pendingConfirm=null;if(R_CAN.test(st))return done(pick(mem,"canC"));if(R_CFM.test(st))return ms>p.expiresAt?done(pick(mem,"exp")):p.type==="timer_all_on"?(mem.lastTimerRelays=[9],ts(9,1,p.seconds),done(pick(mem,"tAOnD",{d:formatDuration(p.seconds)}))):(sL(ALL,"all_on"),aSw("turn_on"),done(pick(mem,"doneOn")))}
if(/^(?:never ?mind|forget it|scratch that)$/.test(st))return done(pick(mem,"canC"));
st=st.replace(/^(?:no,? wait|wait,? no|actually,? no)[,! ]*/,"");
if(!st&&wk0!==cl)return done(pick(mem,"greet"));if(/\b(?:never ?mind|forget it)$/.test(st)&&st.split(" ").length>2)return done(pick(mem,"canC"));
const cls=splitC(st),neg={},sitU=[];let pNeg=0;
for(let i=0;i<cls.length;i++){
const rc=cls[i].t,sep=i?cls[i-1].s:"",c=trm(rc.replace(/^(?:please|kindly|just|actually|instead|and|or) /g,"").replace(/ please$/,"")),h=r=>r.test(c);if(!c)continue;
if(pNeg&&(sep==="and"||sep==="or")&&!/\b(?:just|instead|only|actually)\b/.test(rc)&&!h(R_NEG)){const t=resT(c,ns);t.xs.forEach(x=>neg[x]=1);say(t.xs.length?`Leaving ${nof(t.xs,ns)} alone too.`:"Leaving that alone too.");continue}
if(h(R_NEG)){pNeg=1;const nt=resT(c,ns);if(nt.all)P("negA");else if(h(/\bauto(?:matic)? ?mode\b/))say("Leaving auto mode as is.");else if(nt.xs.length){nt.xs.forEach(x=>neg[x]=1);const x=nt.xs[0];say(pick(mem,"neg1",{n:nof(nt.xs,ns)})+(nt.xs.length===1&&(h(/\bkeep\b.*\bon\b/)&&rl[x]===false?" It is off.":h(/\bleave\b.*\boff\b/)&&rl[x]===true?" It is on.":"")))}else say("Leaving that alone.");continue}
pNeg=0;
if(h(/^(?:hi|hello|hey|yo|greetings|good (?:morning|afternoon|evening)|how are you|what'?s up)(?: there)?$/)){const m=/(morning|afternoon|evening)/.exec(c);m?P("tod",{g:m[1],G:m[1][0].toUpperCase()+m[1].slice(1)}):P(h(/how/)?"howru":"greet");continue}
if(h(/^(?:thanks|thank you|awesome|cool|great)(?: june)?$/)){P("thanks");continue}
if(h(/\b(?:help|what can you do|commands|examples)\b/)){say("Speak naturally, chain actions, say turn it off for context, set timers, check sensors, or use negations like do not touch the light. I ask before turning all eight on.");continue}
const sit=SIT.find(([r])=>h(r));if(sit){const[,x,a,k]=sit;x<0?(aSw("turn_off"),sL(ALL,"all_off"),P(k)):(sw(x,a),sL([x],a),P(k,{n:ns[x],e:""}),sitU.push({idx:x,action:a,repIdx:rep.length-1}));continue}
if(h(/^(?:do (?:that|it) again|repeat(?: that)?|same again|again)$/)){const la=mem.lastAction,lr=mem.lastRelays;say(!la?"Nothing to repeat.":la==="all_on"||(la==="turn_on"&&lr.length===8)?askAll("all_on"):la==="all_off"?(aSw("turn_off"),"All off again."):lr.length?(lr.forEach(x=>sw(x,la)),`Repeating for ${nof(lr,ns)}.`):"Which switch?");continue}
if(h(/\b(?:cancel|stop|clear|remove|delete|abort)\b/)&&(h(/\b(?:timers?|countdowns?)\b/)||(h(/\b(?:it|that|this)\b/)&&mem.lastTimerRelays.length&&!h(/\b(?:turn|switch)\b/)))){
if(h(/\b(?:all|everything|every)\b/)||h(/^clear timers?$/)){add({type:"timer_cancel_all"});sT([]);P("tCanA")}
else{const rs=c.replace(/\b(?:cancel|stop|clear|remove|delete|abort|the|my|timers?|countdowns?|for|on|active|running)\b/g," ").trim(),t=rs?resT(rs,ns):{xs:[]},lt=mem.lastTimerRelays;if(t.ab)say(askA(t.ab));else if(t.all){tc(9);sT([]);say("Cancelled all-switch timer.")}else if(t.xs.length){t.xs.forEach(x=>tc(x+1));sT(t.xs.map(x=>x+1));P("tCan1",{n:nof(t.xs,ns)})}else if(lt.length){lt.forEach(tc);say(`Cancelled ${jn(lt.map(tNm))} timer.`);sT([])}else if(tm.length===1){tc(tm[0].ch);say(`Cancelled ${tNm(tm[0].ch)} timer.`)}else say(tm.length?`Timers on ${jn(tm.map(x=>tNm(x.ch)))}. Which one?`:"No active timers.")}continue}
const dur=exDur(c);
if(h(/\b(?:timers?|countdowns?|how long(?: is)? left|time left|when (?:does|will))\b/)&&!dur){const qt=resT(c.replace(/\b(?:timers?|countdowns?|active|running|any|my|list|show|status|check|left|remaining|on|for|is|are|there|the|when|does|will|turn|off)\b/g," "),ns);if(qt.ab)say(askA(qt.ab));else if(qt.xs.length===1){const q=qt.xs[0],f=tm.find(x=>x.ch===q+1);mem.lastRelays=[q];say(f?(sT([q+1]),`${ns[q]} turns ${f.act?"on":"off"} in ${formatDuration(f.rem)}.`):`No timer for ${ns[q]}.`)}else if(!tm.length)P("tNone");else{tm.length===1&&sT([tm[0].ch]);say(tm.map(x=>`${tNm(x.ch)} turns ${x.act?"on":"off"} in ${formatDuration(x.rem)}`).join(". ")+".")}continue}
if(dur){const dA=getAct(dur.rest),tr=resT(dur.rest.replace(/\b(?:set|schedule|timer|countdown|for)\b/g," "),ns);if(tr.oor||tr.ab||tr.bad||!dA||dA==="toggle"){say(tr.oor?OOR:tr.ab?askA(tr.ab):tr.bad?"Which switch to exclude?":"Turn it on or off?");continue}const b=+(dA==="turn_on"),dT=formatDuration(dur.sec);if(tr.all)b?say(askAll("timer_all_on",dur.sec)):(ts(9,0,dur.sec),sT([9]),P("tAOff",{d:dT}));else{const xs=tr.xs.length?tr.xs:tr.pro?mem.lastRelays:[];if(!xs.length)say("Which switch?");else{xs.forEach(x=>ts(x+1,b,dur.sec));sT(xs.map(x=>x+1));mem.lastRelays=[...xs];P("tSet",{n:tr.ex.length&&xs.length===8-tr.ex.length?"everything":nof(xs,ns),a:b?"on":"off",d:dT,e:tr.ex.length?` except ${nof(tr.ex,ns)}`:""})}}continue}
if(h(/\b(?:what time|what(?:'s|s| is) the time|tell me the time|current time)\b|^(?:the )?time$/)){const hr=now.getHours(),mn=now.getMinutes();P("time",{t:`${hr%12||12}:${mn<10?"0"+mn:mn} ${hr>=12?"PM":"AM"}`});continue}
if(h(/\b(?:what day is it|what(?:'s|s| is) the date|today'?s? date|current date)\b|^(?:the )?date$/)){P("date",{d:`${DAY[now.getDay()]}, ${MON[now.getMonth()]} ${now.getDate()}`});continue}
if(h(/\b(?:auto(?:matic)?|manual) ?mode\b/)){const k="auto_mode",am=ctx.autoMode;if((hadQ||h(/\b(?:is|status|check)\b/))&&!h(/\b(?:turn|switch|enable|disable|set|toggle|flip)\b/))say(am==null?`Auto mode ${UV}.`:`Auto mode is ${am?"on":"off"}.`);else if(h(/\b(?:toggle|flip)\b/)){add({type:k,action:"toggle"});say("Toggling auto mode.")}else{const o=!h(/\b(?:manual|off|disable)\b/);!o||h(/\b(?:on|enable)\b/)?(add({type:k,action:o?"turn_on":"turn_off"}),say(`Auto mode ${o?"on":"off"}.`)):say("Turn auto mode on or off?")}continue}
const sen=[[/\b(?:mq-?2|mq 2|gas|smoke)\b/,()=>`${isN(ctx.mq2)?`MQ-2 reads ${ctx.mq2.toFixed(2)} volts.`:`MQ-2 ${UV}.`} Note: ${MQ}.`],[/\b(?:temp(?:erature)?|how (?:hot|warm|cold)|degrees)\b/,()=>bme(ctx,"temperature",ctx.temp,v=>pick(mem,"temp",{v:v.toFixed(1)}))],[/\bhumid/,()=>bme(ctx,"humidity",ctx.hum,v=>`Humidity is ${Math.round(v)} percent.`)],[/\b(?:pressure|baromet|hpa)/,()=>bme(ctx,"pressure",ctx.press,v=>`Pressure is ${Math.round(v)} hectopascals.`)],[/\b(?:motion|movement|pir|occupancy)\b/,()=>ctx.motion==null?`Motion ${UV}.`:ctx.motion?"Motion detected.":"No motion."]].find(([r])=>h(r));
if(sen){say(sen[1]());continue}
if(h(/\b(?:diag(?:nostic)?s?|hardware|health|bme(?:280)?|mcp(?:23017)?|wi-?fi|signal|rssi|sensors?)\b/)){const b=[],a=h(/\b(?:diag|hardware|health)/),s=h(/\bsensors?\b/),bc=ctx.bmeConnected,ri=ctx.rssi,cs=v=>v===true?"connected":v===false?"not connected":"unknown";(a||s||h(/\bbme/))&&b.push(`BME280 is ${cs(bc)}`);(a||s||h(/\bmcp/))&&b.push(`MCP23017 is ${cs(ctx.mcpConnected)}`);(a||h(/\b(?:wi-?fi|signal|rssi)/))&&b.push(isN(ri)?`Wi-Fi ${ri>=-60?"strong":ri>=-70?"good":ri>=-80?"fair":"weak"} at ${ri<0?"minus "+Math.abs(Math.round(ri)):Math.round(ri)} decibels`:`Wi-Fi ${UV}`);s&&(bc===true&&isN(ctx.temp)&&b.push(`${ctx.temp.toFixed(1)} ${DC}`),bc===true&&isN(ctx.hum)&&b.push(`${Math.round(ctx.hum)} percent humidity`),b.push(`${isN(ctx.mq2)?`MQ-2 ${ctx.mq2.toFixed(2)} volts, `:""}${MQ}`));say(b.join(". ")+".");continue}
if(h(/^(?:status|room status|summary|report)$|\b(?:what(?:'s|s| is) (?:on|off)|which (?:switches|relays) are (?:on|off)|anything on)\b/)){const o=[],f=[];rl.forEach((v,x)=>v===true?o.push(ns[x]):v===false&&f.push(ns[x]));const k=o.length+f.length,uv=`Switch states ${UV}`,t=ctx.temp,bc=ctx.bmeConnected;if(h(/\boff\b/))say(!k?uv+".":f.length?`Off: ${jn(f)}.`:"All known on.");else if(h(/\bon\b/))say(!k?uv+".":o.length?`On: ${jn(o)}.`:"All switches off.");else{const p=[!k?uv:o.length?`On: ${jn(o)}`:"All switches off"];ctx.autoMode!=null&&p.push(`auto mode is ${ctx.autoMode?"on":"off"}`);bc===false?p.push("BME280 is not connected"):isN(t)&&p.push(`${t.toFixed(1)} ${DC}`);tm.length&&p.push(`${tm.length} timer${tm.length===1?"":"s"} active`);say(p.join(". ")+".")}continue}
const tgt=resT(c,ns),isQ=h(/^(?:is|are|check(?: the)?)\b/)||(hadQ&&!h(/\b(?:turn|switch|put|flip|toggle|kill|shut|power|can|could|would|will|please|let'?s)\b/));
if(isQ&&(tgt.xs.length||tgt.ab||tgt.oor)){say(tgt.oor?OOR:tgt.ab?askA(tgt.ab):(mem.lastRelays=[...tgt.xs],tgt.xs.map(x=>`${ns[x]} is ${rl[x]===true?"on":rl[x]===false?"off":UV}`).join(", ")+"."));continue}
if(tgt.oor||tgt.ab||tgt.bad){say(tgt.oor?OOR:tgt.ab?askA(tgt.ab):"Which switch to exclude?");continue}
const act=getAct(c);
if(act){if(tgt.all){act==="turn_on"?say(askAll("all_on")):act==="turn_off"?(aSw("turn_off"),sL(ALL,"all_off"),P("allOff")):say("I can turn all off or ask before all on.");continue}const ef=tgt.xs.length?tgt.xs:tgt.pro?mem.lastRelays:[];if(!ef.length){P("which",{v:act.replace("_"," ")});continue}ef.forEach(x=>sw(x,act));sL(ef,act);const e=tgt.ex.length?` except ${nof(tgt.ex,ns)}`:"",n=tgt.ex.length&&ef.length===8-tgt.ex.length?"everything":nof(ef,ns);act==="toggle"?(ef.length===1&&rl[ef[0]]!==null?P("tog",{n,w:rl[ef[0]]?"off":"on"}):say(`Toggling ${n}.`)):P(act==="turn_on"?"on":"off",{n,e});continue}
if(tgt.xs.length){mem.lastRelays=[...tgt.xs];say(`Turn ${nof(tgt.xs,ns)} on or off?`);continue}
P("fb");
}
const t1=a=>a.type==="switch"&&(a.action==="turn_on"||(a.action==="toggle"&&rl[a.idx]!==true));
if(Object.keys(neg).length&&sitU.length){const sup=sitU.filter(u=>neg[u.idx]);if(sup.length){actions=actions.filter(a=>!(a.type==="switch"&&neg[a.idx]&&sup.some(u=>u.idx===a.idx&&u.action===a.action)));sup.forEach(u=>rep[u.repIdx]=`Leaving ${ns[u.idx]} alone.`);mem.lastRelays=mem.lastRelays.filter(x=>!neg[x])}}
const tmOn=actions.filter(a=>a.type==="timer_set"&&a.action===1),tmSet=new Set();tmOn.forEach(a=>a.target===9?ALL.forEach(x=>tmSet.add(x)):tmSet.add(a.target-1));
if(needsConfirmation){actions=[];const p=mem.pendingConfirm;rep=[p&&p.type==="timer_all_on"?`Confirm all eight on in ${formatDuration(p.seconds)}?`:pick(mem,"askOn")]}else if(new Set(actions.filter(t1).map(a=>a.idx)).size===8){actions=[];rep=[askAll("all_on")]}else if(tmSet.size===8){actions=[];rep=[askAll("timer_all_on",tmOn[0].seconds)]}
return done();
}
G.RyvoNLU={process,createMemory,parseDuration,formatDuration};
})(typeof globalThis!=="undefined"?globalThis:window);

/* --- ryvo_voice.js --- */
(() => {
"use strict";

const KEY = "ryvo_voice_prefs";
const PREVIEW_TEXT = "Hi, I'm June. Ready whenever you need me.";
const wr = (p) => new RegExp(`(?:^|[^a-z0-9])(${p})(?:$|[^a-z0-9])`, "i");
const NAT_RE = wr("natural|neural|online|enhanced|wavenet|premium|siri|studio|journey|chirp");
const NET_RE = wr("network");
const CMP_RE = wr("compact");
const IN_RE = wr("neerja|prabhat|rishi|veena|heera|lekha|swara|kavya|isha|ananya");
const NOV_RE = wr("zarvox|albert|bubbles|bad news|bahh|bells|boing|cellos|deranged|good news|hysterical|jester|organ|princess|ralph|superstar|trinoids|whisper|wobble|junior|kathy|fred|grandma|grandpa|eddy|flo|reed|rocko|sandy|shelley|eloquence");
const INV_RE = /[\u200B-\u200F\u202A-\u202E\u2060-\u206F\u20E3\uFE00-\uFE0F\uFEFF]/g;
const SYM_RE = /[\p{Extended_Pictographic}\u{1F000}-\u{1FAFF}\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\u{E0020}-\u{E007F}\u2190-\u21FF\u2500-\u27BF\u2B00-\u2BFF©®™•·‣⁃◦§¶†‡]/gu;
const ACRO = [
  [/\bMQ-?2\b/gi, "M Q 2"], [/\bBME-?280\b/gi, "B M E 280"], [/\bMCP-?23017\b/gi, "M C P 2 3 0 1 7"],
  [/\bESP-?32\b/gi, "E S P 32"], [/\bOTA\b/gi, "O T A"], [/\bJUNE\b/g, "June"],
];
const REG = { gb: 10, au: 8, us: 6 };

const isFn = (v) => typeof v === "function";
const isObj = (v) => !!(v && typeof v === "object");
const str = (v) => (typeof v === "string" ? v : "");
const lc = (a, b) => a.localeCompare(b);
const safe = (f) => { try { return f(); } catch { return undefined; } };
const snum = (n) => (n[0] === "-" ? `minus ${n.slice(1)}` : n);
const clamp = (v, lo, hi, fb) => {
  if (v == null || v === "" || typeof v === "boolean") return fb;
  const n = Number(v);
  return Number.isFinite(n) ? (n < lo ? lo : n > hi ? hi : n) : fb;
};

function applyPrefs(dst, src) {
  if (!isObj(src)) return;
  if ("voiceURI" in src) dst.voiceURI = str(src.voiceURI);
  if ("rate" in src) dst.rate = clamp(src.rate, 0.6, 1.6, dst.rate);
  if ("pitch" in src) dst.pitch = clamp(src.pitch, 0.7, 1.4, dst.pitch);
  if ("muted" in src) dst.muted = Boolean(src.muted);
}

function rankVoices(voices) {
  if (!Array.isArray(voices) || !voices.length) return [];
  const seen = new Map();
  for (const v of voices) {
    if (!isObj(v)) continue;
    const voiceURI = str(v.voiceURI);
    const name = str(v.name).trim();
    const lang = str(v.lang).trim();
    const localService = !!v.localService;
    const nl = lang.replace(/_/g, "-").toLowerCase();
    const isEnIn = nl === "en-in" || nl.startsWith("en-in-");
    const isEn = isEnIn || nl === "en" || nl.startsWith("en-");
    const meta = `${name} ${voiceURI}`;
    const isNatural = NAT_RE.test(meta), novel = NOV_RE.test(name), rem = localService ? 0 : 1;
    const net = NET_RE.test(meta) ? 1 : 0, cmp = CMP_RE.test(meta) ? -10 : 0;
    const score = isEnIn
      ? (novel ? 80 : 300 + (isNatural ? 100 : 0) + (IN_RE.test(name) ? 40 : 0) + rem * 20 + net * 10 + cmp)
      : isEn
        ? (novel ? 50 : 120 + (isNatural ? 80 : 0) + (REG[nl.slice(3, 5)] || 2) + rem * 12 + net * 6 + cmp)
        : (isNatural ? 5 : 0) + rem * 2;
    const key = voiceURI.trim() || `${name.toLowerCase()}\0${nl}`;
    const entry = { voiceURI, name, lang, localService, isEnIn, isNatural, score, raw: v };
    const prev = seen.get(key);
    if (!prev || score > prev.score) seen.set(key, entry);
  }
  return [...seen.values()].sort((a, b) =>
    b.score - a.score || lc(a.name, b.name) || lc(a.lang, b.lang) || lc(a.voiceURI, b.voiceURI)
  );
}

function sanitizeForSpeech(text) {
  if (text == null) return "";
  let s = String(text);
  if (!s.trim()) return "";
  s = s.replace(INV_RE, "")
    .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
    .replace(SYM_RE, " ")
    .replace(/<[-=]+>?|[-=]+>/g, " ")
    .replace(/(\d)\s*[–—]\s*(\d)/g, "$1 to $2")
    .replace(/\s*[–—]\s*/g, ", ")
    .replace(/…/g, ".")
    .replace(/[*_`#~]+/g, " ")
    .replace(/(-?\d+(?:\.\d+)?)\s*°\s*[fF](?![a-zA-Z])/g, (_, n) => `${snum(n)} degrees Fahrenheit`)
    .replace(/(-?\d+(?:\.\d+)?)\s*°\s*(?:[cC](?![a-zA-Z]))?/g, (_, n) => `${snum(n)} degrees`)
    .replace(/(-?\d+(?:\.\d+)?)\s*%/g, (_, n) => `${snum(n)} percent`)
    .replace(/(\d+(?:\.\d+)?)\s*[vV](?![a-zA-Z0-9])/g, (_, n) => `${n} ${+n === 1 ? "volt" : "volts"}`)
    .replace(/(?:^|(?<=[\s(,;:/]))(-?\d+(?:\.\d+)?)\s*dBm(?![a-zA-Z0-9])/gi, (_, n) => `${snum(n)} decibels`)
    .replace(/(\d+(?:\.\d+)?)\s*hPa(?![a-zA-Z0-9])/gi, "$1 hectopascals")
    .replace(/(?:^|(?<=[\s(,;:/]))(\d+(?:\.\d+)?)\s*s(?![a-zA-Z0-9'-])/g, (m, n) =>
      !/\s/.test(m) && /^(?:1[89]\d0|20\d0)s$/.test(m) ? m : `${n} ${+n === 1 ? "second" : "seconds"}`);
  for (const [re, rep] of ACRO) s = s.replace(re, rep);
  return s.replace(/[°%()[\]{}|\\/<>^+=@]/g, " ")
    .replace(/\s+-\s+/g, ", ")
    .replace(/\s+:\s+/g, " ")
    .replace(/\s+([.,!?;:])/g, "$1")
    .replace(/([,;:])(?:\s*[,;:])+/g, "$1")
    .replace(/\s+/g, " ")
    .replace(/^[\s,;:\-.!?]+|[\s,;:\-]+$/g, "");
}

function create(opts) {
  const o = isObj(opts) ? opts : {};
  const store = "storage" in o ? o.storage : safe(() => globalThis.localStorage);
  const syn = "synth" in o ? o.synth : safe(() => globalThis.speechSynthesis);
  const prefs = {
    voiceURI: "",
    rate: clamp(o.defaultRate, 0.6, 1.6, 0.98),
    pitch: clamp(o.defaultPitch, 0.7, 1.4, 1.02),
    muted: false,
  };
  if (store && isFn(store.getItem)) applyPrefs(prefs, safe(() => JSON.parse(store.getItem(KEY) || "null")));

  const save = () => store && isFn(store.setItem) && safe(() => store.setItem(KEY, JSON.stringify(prefs)));
  const isSupported = () => !!(syn && isFn(syn.speak) && isFn(syn.cancel) && isFn(syn.getVoices) && isFn(safe(() => globalThis.SpeechSynthesisUtterance)));
  const getVoices = () => (syn && isFn(syn.getVoices) ? safe(() => rankVoices(syn.getVoices())) || [] : []);
  const getSelectedVoice = () => {
    const l = getVoices();
    return l.length ? (prefs.voiceURI && l.find((v) => v.voiceURI === prefs.voiceURI)) || l[0] : null;
  };
  const stop = () => { if (syn && isFn(syn.cancel)) safe(() => syn.cancel()); };
  const getPrefs = () => ({ ...prefs });

  function onVoicesChange(cb) {
    if (!isFn(cb)) return () => {};
    const call = (l) => safe(() => cb(l));
    const init = getVoices();
    if (init.length) call(init);
    if (!syn) return () => {};
    const fn = () => call(getVoices());
    if (isFn(syn.addEventListener)) {
      try { syn.addEventListener("voiceschanged", fn); } catch { return () => {}; }
      return () => safe(() => isFn(syn.removeEventListener) && syn.removeEventListener("voiceschanged", fn));
    }
    if ("onvoiceschanged" in syn) {
      const prev = syn.onvoiceschanged;
      let on = true;
      const wrap = function (e) { if (isFn(prev)) safe(() => prev.call(this, e)); if (on) fn(); };
      try { syn.onvoiceschanged = wrap; } catch { return () => {}; }
      return () => { on = false; safe(() => { if (syn.onvoiceschanged === wrap) syn.onvoiceschanged = prev || null; }); };
    }
    return () => {};
  }

  function setPrefs(partial) {
    const wasMuted = prefs.muted;
    applyPrefs(prefs, partial);
    save();
    if (!wasMuted && prefs.muted) stop();
    return getPrefs();
  }

  function speak(text, force = false) {
    if ((!force && prefs.muted) || !isSupported()) return false;
    const clean = sanitizeForSpeech(text);
    if (!clean) return false;
    stop();
    try {
      const utt = new globalThis.SpeechSynthesisUtterance(clean);
      const sel = getSelectedVoice();
      if (sel && sel.raw) utt.voice = sel.raw;
      utt.lang = sel && sel.lang ? sel.lang.replace(/_/g, "-") : "en-IN";
      utt.rate = prefs.rate;
      utt.pitch = prefs.pitch;
      syn.speak(utt);
      return true;
    } catch {
      return false;
    }
  }

  return { isSupported, getVoices, getSelectedVoice, onVoicesChange, getPrefs, setPrefs, speak, preview: () => speak(PREVIEW_TEXT, true), stop };
}

globalThis.RyvoVoice = { create, rankVoices, sanitizeForSpeech, PREVIEW_TEXT };
})();

/* --- ryvo_app.js --- */
(() => {
  "use strict";

  const NLU = globalThis.RyvoNLU;
  const Voice = globalThis.RyvoVoice;

  const DEFAULT_NAMES = [
    "Light",
    "Fan",
    "Spare 3",
    "Spare 4",
    "Spare 5",
    "Spare 6",
    "Spare 7",
    "Spare 8",
  ];
  const RELAY_NAMES = [
    "Relay 1",
    "Relay 2",
    "Relay 3",
    "Relay 4",
    "Relay 5",
    "Relay 6",
    "Relay 7",
    "Relay 8",
  ];
  const CMD_TIMEOUT_MS = 5000;

  function safeGet(key, fallback) {
    try {
      const v = localStorage.getItem(key);
      return v === null ? fallback : v;
    } catch {
      return fallback;
    }
  }

  function safeSet(key, val) {
    try {
      localStorage.setItem(key, val);
    } catch {}
  }

  function loadNames() {
    try {
      const raw = safeGet("ryvo_names", "");
      if (raw) {
        const arr = JSON.parse(raw);
        if (Array.isArray(arr) && arr.length === 8) {
          return arr.map((s, i) => String(s || "").trim().slice(0, 22) || DEFAULT_NAMES[i]);
        }
      }
    } catch {}
    return [...DEFAULT_NAMES];
  }

  function saveNames() {
    safeSet("ryvo_names", JSON.stringify(state.names));
  }

  function ensureHeadTags() {
    document.title = "Ryvo · Room 1";
    if (!document.querySelector('meta[name="viewport"]')) {
      const vp = document.createElement("meta");
      vp.name = "viewport";
      vp.content = "width=device-width,initial-scale=1,viewport-fit=cover";
      document.head.appendChild(vp);
    }
    if (!document.querySelector('meta[name="theme-color"]')) {
      const tc = document.createElement("meta");
      tc.name = "theme-color";
      tc.id = "ryvo-theme-color";
      document.head.appendChild(tc);
    }
  }

  function sleep(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
  }

  const prefersDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
  const savedTheme = safeGet("ryvo_theme", "");
  const voice = Voice.create({ defaultRate: 0.98, defaultPitch: 1.02 });

  const state = {
    theme: savedTheme === "dark" || savedTheme === "light" ? savedTheme : (prefersDark ? "dark" : "light"),
    view: "room",
    editing: false,
    relays: Array(8).fill(null),
    busy: Array(8).fill(false),
    names: loadNames(),
    autoMode: null,
    bmeConnected: null,
    mcpConnected: null,
    temp: null,
    hum: null,
    press: null,
    mq2: null,
    motion: null,
    rssi: null,
    fanThresh: null,
    motionTimeout: null,
    uptime: null,
    timers: [],
    timersSyncedAt: 0,
    timerSig: "",
    timersBusy: false,
    allBusy: false,
    juneMemory: NLU.createMemory(),
    conn: "connecting",
    lastSeen: 0,
    gotAnyState: false,
  };

  // Serialize all timer register updates so concurrent taps/commands never interleave
  let timerQueue = Promise.resolve();
  function runTimerOp(fn) {
    const next = timerQueue.then(fn, fn);
    timerQueue = next.catch(() => {});
    return next;
  }

  function disableAllConfirmButtons() {
    document.querySelectorAll(".msg-confirm-row button").forEach((b) => {
      b.disabled = true;
    });
    document.querySelectorAll(".msg-confirm-row").forEach((row) => {
      row.style.opacity = "0.45";
    });
  }

  function el(tag, cls, text) {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function svgEl(pathMarkup) {
    const s = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    s.setAttribute("viewBox", "0 0 24 24");
    s.setAttribute("fill", "none");
    s.setAttribute("stroke", "currentColor");
    s.innerHTML = pathMarkup;
    return s;
  }

  const $ = (id) => document.getElementById(id);

  function buildUI() {
    ensureHeadTags();
    const mount = document.querySelector("esp-app") || document.body;
    mount.textContent = "";

    const shell = el("div", "app-shell");

    // Top bar
    const topbar = el("header", "topbar");
    const left = el("div");
    const brand = el("div", "brand");
    brand.appendChild(el("span", "wordmark", "RYVO"));
    const roomTag = el("span", "room-tag", "Room 1");
    roomTag.id = "roomTag";
    brand.appendChild(roomTag);
    const connPill = el("div", "conn-pill warn");
    connPill.id = "connPill";
    connPill.appendChild(el("span", "conn-dot"));
    const connText = el("span", "", "Connecting…");
    connText.id = "connText";
    connPill.appendChild(connText);
    left.append(brand, connPill);

    const actions = el("div", "top-actions");
    const renameBtn = el("button", "tool-btn", "Rename");
    renameBtn.id = "editNamesBtn";
    renameBtn.type = "button";
    const themeBtn = el("button", "tool-btn");
    themeBtn.id = "themeBtn";
    themeBtn.type = "button";
    themeBtn.title = "Toggle light/dark mode";
    themeBtn.setAttribute("aria-label", "Toggle light or dark mode");
    const authBtn = el("button", "tool-btn");
    authBtn.id = "authBtn";
    authBtn.type = "button";
    authBtn.title = "Protected by HTTP Basic Auth";
    authBtn.setAttribute("aria-label", "Authentication status");
    authBtn.appendChild(svgEl('<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>'));
    actions.append(renameBtn, themeBtn, authBtn);
    topbar.append(left, actions);

    // Error banner
    const errBanner = el("div", "err-banner");
    errBanner.id = "errBanner";
    errBanner.setAttribute("role", "alert");
    const errInner = el("div");
    errInner.appendChild(el("span", "err-title", "Command failed"));
    const errText = el("span");
    errText.id = "errText";
    errInner.appendChild(errText);
    const errClose = el("button", "err-close", "Dismiss");
    errClose.id = "errClose";
    errClose.type = "button";
    errBanner.append(errInner, errClose);

    // Mobile tabs
    const tabs = el("nav", "view-tabs");
    tabs.setAttribute("aria-label", "Views");
    const tabRoom = el("button", "view-tab active", "Room Plate");
    tabRoom.id = "tabRoom";
    tabRoom.type = "button";
    const tabJune = el("button", "view-tab", "JUNE Chat");
    tabJune.id = "tabJune";
    tabJune.type = "button";
    tabs.append(tabRoom, tabJune);

    const workspace = el("div", "workspace");

    // Room pane
    const roomPane = el("section", "room-pane");
    roomPane.id = "roomPane";

    const telemetry = el("div", "telemetry");
    const mkMetric = (label, src, id, noteText) => {
      const m = el("div", "metric");
      const lb = el("div", "metric-label");
      lb.append(el("span", "", label), el("span", "", src));
      const val = el("div", "metric-val missing", "—");
      val.id = id;
      m.append(lb, val);
      if (noteText !== undefined) {
        m.appendChild(el("div", "metric-note", noteText));
      }
      return m;
    };
    telemetry.append(
      mkMetric("Temp", "BME280", "mTemp"),
      mkMetric("Humidity", "BME280", "mHum"),
      mkMetric("Motion", "GPIO27", "mMotion"),
      mkMetric("Gas Voltage", "MQ-2", "mGas", "Not a safety alarm")
    );
    const mMotionSub = el("div", "metric-sub", "waiting…");
    mMotionSub.id = "mMotionSub";
    telemetry.children[2].appendChild(mMotionSub);

    const autoStrip = el("div", "auto-strip");
    const autoMeta = el("div", "auto-meta");
    const autoTitle = el("div", "auto-title");
    autoTitle.appendChild(el("span", "", "Auto Mode"));
    const autoStateTag = el("span", "room-tag", "—");
    autoStateTag.id = "autoStateTag";
    autoTitle.appendChild(autoStateTag);
    autoMeta.append(autoTitle, el("div", "auto-desc", "Motion controls light. Temp controls fan. MQ-2 controls nothing."));
    const autoToggle = el("button", "toggle-pill");
    autoToggle.id = "autoToggle";
    autoToggle.type = "button";
    autoToggle.setAttribute("aria-pressed", "false");
    autoToggle.setAttribute("aria-label", "Toggle Auto Mode");
    autoStrip.append(autoMeta, autoToggle);

    // Active ESP32 Timers strip (auto-hidden when none active)
    const timersStrip = el("div", "timers-strip");
    timersStrip.id = "timersStrip";
    const timersHead = el("div", "timers-head");
    timersHead.appendChild(el("span", "plate-title", "Active ESP32 Timers"));
    const cancelAllBtn = el("button", "reset-link", "Cancel all");
    cancelAllBtn.id = "cancelAllTimersBtn";
    cancelAllBtn.type = "button";
    timersHead.appendChild(cancelAllBtn);
    const timersList = el("div", "timers-list");
    timersList.id = "timersList";
    timersStrip.append(timersHead, timersList);

    // Expandable node diagnostics
    const detailsBar = el("div", "details-bar");
    const detailsToggle = el("button", "details-toggle");
    detailsToggle.id = "detailsToggle";
    detailsToggle.type = "button";
    detailsToggle.appendChild(el("span", "", "Node Details & Diagnostics"));
    const detailsArrow = el("span", "", "+");
    detailsArrow.id = "detailsArrow";
    detailsToggle.appendChild(detailsArrow);

    const detailsBody = el("div", "details-body");
    detailsBody.id = "detailsBody";
    const mkDetail = (label, id) => {
      const box = el("div", "detail-kv");
      box.appendChild(el("span", "", label));
      const strong = el("strong", "", "—");
      strong.id = id;
      box.appendChild(strong);
      return box;
    };
    const mkStepper = (label, id, onDelta) => {
      const box = el("div", "detail-kv");
      box.appendChild(el("span", "", label));
      const row = el("div", "stepper");
      const minus = el("button", "step-btn", "−");
      minus.type = "button";
      const val = el("strong", "", "—");
      val.id = id;
      const plus = el("button", "step-btn", "+");
      plus.type = "button";
      minus.addEventListener("click", () => onDelta(-1));
      plus.addEventListener("click", () => onDelta(1));
      row.append(minus, val, plus);
      box.appendChild(row);
      return box;
    };
    detailsBody.append(
      mkDetail("Pressure", "dPress"),
      mkDetail("Wi-Fi Signal", "dWifi"),
      mkDetail("BME280 Sensor", "dBme"),
      mkDetail("MCP23017 Wall Switches", "dMcp"),
      mkStepper("Fan Temp Threshold", "dFanThresh", (d) => adjustNumber("Fan Temp Threshold", state.fanThresh, d * 0.5, 18, 40)),
      mkStepper("Motion Light Timeout", "dMotTimeout", (d) => adjustNumber("Motion Light Timeout", state.motionTimeout, d * 10, 10, 600))
    );
    detailsBar.append(detailsToggle, detailsBody);

    // 8-channel wall plate
    const plateWrap = el("div", "plate-wrap");
    const plateHead = el("div", "plate-head");
    plateHead.appendChild(el("span", "plate-title", "8-Channel Switch Plate"));
    const activeCount = el("span", "plate-count", "0 / 8 ON");
    activeCount.id = "activeCount";
    plateHead.appendChild(activeCount);

    const editHint = el("div", "edit-hint");
    editHint.id = "editHint";
    editHint.appendChild(el("span", "", "Tap any name to rename · saved on this phone"));
    const resetNamesBtn = el("button", "reset-link", "Reset defaults");
    resetNamesBtn.id = "resetNamesBtn";
    resetNamesBtn.type = "button";
    editHint.appendChild(resetNamesBtn);

    const switchPlate = el("div", "switch-plate");
    switchPlate.id = "switchPlate";

    const confirmSheet = el("div", "confirm-sheet");
    confirmSheet.id = "allOnConfirm";
    confirmSheet.appendChild(el("div", "confirm-copy", "Turn on all 8 switches? Make sure connected loads are safe before confirming."));
    const cActions = el("div", "confirm-actions");
    const allOnCancel = el("button", "btn-ghost", "Cancel");
    allOnCancel.id = "allOnCancel";
    allOnCancel.type = "button";
    const allOnYes = el("button", "btn-solid-accent", "Confirm All On");
    allOnYes.id = "allOnYes";
    allOnYes.type = "button";
    cActions.append(allOnCancel, allOnYes);
    confirmSheet.appendChild(cActions);

    const masterRow = el("div", "master-row");
    const allOffBtn = el("button", "master-btn master-off", "All Off");
    allOffBtn.id = "allOffBtn";
    allOffBtn.type = "button";
    const allOnBtn = el("button", "master-btn master-on", "All On");
    allOnBtn.id = "allOnBtn";
    allOnBtn.type = "button";
    masterRow.append(allOffBtn, allOnBtn);

    plateWrap.append(plateHead, editHint, switchPlate, confirmSheet, masterRow);
    roomPane.append(telemetry, autoStrip, timersStrip, detailsBar, plateWrap);

    // JUNE pane
    const junePane = el("aside", "june-pane hidden-pane");
    junePane.id = "junePane";
    const juneHead = el("div", "june-head");
    const juneMeta = el("div");
    juneMeta.append(el("div", "june-title", "JUNE"), el("div", "june-sub", "Local browser engine · ESP32 timers"));
    const juneHdrActions = el("div", "top-actions");
    const voiceSettingsBtn = el("button", "tool-btn", "Voice");
    voiceSettingsBtn.id = "voiceSettingsBtn";
    voiceSettingsBtn.type = "button";
    voiceSettingsBtn.setAttribute("aria-expanded", "false");
    const muteBtn = el("button", "tool-btn", "Sound ON");
    muteBtn.id = "ttsBtn";
    muteBtn.type = "button";
    juneHdrActions.append(voiceSettingsBtn, muteBtn);
    juneHead.append(juneMeta, juneHdrActions);

    // Voice Settings Drawer
    const voiceDrawer = el("div", "voice-drawer");
    voiceDrawer.id = "voiceDrawer";

    const vSelectRow = el("div", "voice-field");
    vSelectRow.appendChild(el("label", "voice-label", "Phone voice (prefers natural en-IN)"));
    const vSelect = document.createElement("select");
    vSelect.id = "voiceSelect";
    vSelect.className = "voice-select";
    vSelectRow.appendChild(vSelect);

    const vSliders = el("div", "voice-sliders");
    const mkSlider = (label, id, valId, min, max, step) => {
      const box = el("div", "voice-field");
      const lb = el("label", "voice-label");
      const sp = el("span", "", label);
      const vv = el("span", "voice-readout", "1.00");
      vv.id = valId;
      lb.append(sp, vv);
      const inp = document.createElement("input");
      inp.type = "range";
      inp.id = id;
      inp.min = String(min);
      inp.max = String(max);
      inp.step = String(step);
      inp.className = "voice-range";
      box.append(lb, inp);
      return box;
    };
    vSliders.append(
      mkSlider("Speed", "rateSlider", "rateReadout", 0.6, 1.6, 0.02),
      mkSlider("Pitch", "pitchSlider", "pitchReadout", 0.7, 1.4, 0.02)
    );

    const vActions = el("div", "voice-actions");
    const previewBtn = el("button", "btn-solid-accent", "Preview Voice");
    previewBtn.id = "previewVoiceBtn";
    previewBtn.type = "button";
    const stopSpeechBtn = el("button", "btn-ghost", "Stop");
    stopSpeechBtn.id = "stopSpeechBtn";
    stopSpeechBtn.type = "button";
    vActions.append(previewBtn, stopSpeechBtn);

    const vNote = el("div", "voice-note", "Voices come from your phone. Saved locally in this browser.");
    vNote.id = "voiceNote";

    voiceDrawer.append(vSelectRow, vSliders, vActions, vNote);

    const chatLog = el("div", "chat-log");
    chatLog.id = "chatLog";

    const chips = el("div", "chips");
    [
      ["Status", "status"],
      ["Time", "what time is it"],
      ["Light On", "turn on the light"],
      ["Fan Off 10m", "fan off in 10 minutes"],
      ["Timers", "active timers"],
      ["Cancel Timers", "cancel all timers"],
      ["All Off", "turn off everything"],
      ["All On", "turn on everything"],
    ].forEach(([label, cmd]) => {
      const b = el("button", "chip", label);
      b.type = "button";
      b.addEventListener("click", () => handleJune(cmd));
      chips.appendChild(b);
    });

    const hint = el("div", "composer-hint", "Use your phone keyboard mic button for voice typing (works over HTTP).");
    hint.id = "micHint";

    const composer = el("div", "composer");
    const micBtn = el("button", "mic-btn hidden", "Mic");
    micBtn.id = "micBtn";
    micBtn.type = "button";
    const chatInput = document.createElement("input");
    chatInput.id = "chatInput";
    chatInput.type = "text";
    chatInput.placeholder = "Type or voice-type a command…";
    chatInput.setAttribute("enterkeyhint", "send");
    chatInput.setAttribute("autocomplete", "off");
    const sendBtn = el("button", "send-btn", "Send");
    sendBtn.id = "chatSend";
    sendBtn.type = "button";
    composer.append(micBtn, chatInput, sendBtn);

    junePane.append(juneHead, voiceDrawer, chatLog, chips, hint, composer);
    workspace.append(roomPane, junePane);

    const footer = el("footer", "foot-meta");
    const footLeft = el("span", "", "ESPHome 2026.6.5 · Offline Local UI");
    footLeft.id = "footLeft";
    footer.append(footLeft, el("span", "", "Relays OFF at boot"));

    shell.append(topbar, errBanner, tabs, workspace, footer);
    mount.appendChild(shell);
  }

  function showError(msg) {
    $("errText").textContent = msg;
    $("errBanner").classList.add("show");
  }

  function clearError() {
    $("errBanner").classList.remove("show");
  }

  function setTheme(t) {
    state.theme = t;
    document.documentElement.setAttribute("data-theme", t);
    safeSet("ryvo_theme", t);
    const meta = $("ryvo-theme-color");
    if (meta) meta.content = t === "dark" ? "#10110f" : "#f3f0ea";
    const btn = $("themeBtn");
    btn.textContent = "";
    btn.appendChild(
      svgEl(
        t === "dark"
          ? '<circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M4.9 4.9l1.4 1.4m11.4 11.4 1.4 1.4M2 12h2m16 0h2M4.9 19.1l1.4-1.4m11.4-11.4 1.4-1.4"/>'
          : '<path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8Z"/>'
      )
    );
  }

  function setConn(status, label) {
    state.conn = status;
    const pill = $("connPill");
    pill.className = "conn-pill" + (status === "live" ? "" : status === "offline" ? " offline" : " warn");
    $("connText").textContent = label;
  }

  function fmtUptime(sec) {
    if (sec === null || sec === undefined) return "";
    const h = Math.floor(sec / 3600);
    const m = Math.floor((sec % 3600) / 60);
    return h > 0 ? `Up ${h}h ${m}m` : `Up ${m}m`;
  }

  function fmtClock(sec) {
    const s = Math.max(0, Math.round(sec));
    const h = Math.floor(s / 3600);
    const m = Math.floor((s % 3600) / 60);
    const r = s % 60;
    if (h > 0) return `${h}h ${m}m ${r}s`;
    if (m > 0) return `${m}m ${String(r).padStart(2, "0")}s`;
    return `${r}s`;
  }

  function isValidNum(v) {
    return typeof v === "number" && Number.isFinite(v);
  }

  function renderTelemetry() {
    const bmeOk = state.bmeConnected === true;
    const bmeUnknown = state.bmeConnected === null;

    if (bmeOk && isValidNum(state.temp)) {
      $("mTemp").textContent = state.temp.toFixed(1) + "°C";
      $("mTemp").className = "metric-val";
    } else {
      $("mTemp").textContent = bmeUnknown ? "connecting…" : "not connected";
      $("mTemp").className = "metric-val missing";
    }

    if (bmeOk && isValidNum(state.hum)) {
      $("mHum").textContent = Math.round(state.hum) + "%";
      $("mHum").className = "metric-val";
    } else {
      $("mHum").textContent = bmeUnknown ? "connecting…" : "not connected";
      $("mHum").className = "metric-val missing";
    }

    if (bmeOk && isValidNum(state.press)) {
      $("dPress").textContent = Math.round(state.press) + " hPa";
      $("dPress").className = "";
    } else {
      $("dPress").textContent = bmeUnknown ? "—" : "not connected";
      $("dPress").className = bmeUnknown ? "" : "missing";
    }

    if (state.motion === true) {
      $("mMotion").textContent = "Motion";
      $("mMotion").className = "metric-val motion-on";
      $("mMotionSub").textContent = "detected";
    } else if (state.motion === false) {
      $("mMotion").textContent = "Clear";
      $("mMotion").className = "metric-val";
      $("mMotionSub").textContent = "idle";
    } else {
      $("mMotion").textContent = "—";
      $("mMotion").className = "metric-val missing";
      $("mMotionSub").textContent = "waiting…";
    }

    if (isValidNum(state.mq2)) {
      $("mGas").textContent = state.mq2.toFixed(2) + " V";
      $("mGas").className = "metric-val";
    } else {
      $("mGas").textContent = state.gotAnyState ? "not connected" : "—";
      $("mGas").className = "metric-val missing";
    }

    $("dBme").textContent = state.bmeConnected === true ? "connected" : (state.bmeConnected === false ? "not connected" : "—");
    $("dBme").className = state.bmeConnected === false ? "missing" : "";
    $("dMcp").textContent = state.mcpConnected === true ? "connected" : (state.mcpConnected === false ? "not connected" : "—");
    $("dMcp").className = state.mcpConnected === false ? "missing" : "";
    $("dWifi").textContent = isValidNum(state.rssi) ? Math.round(state.rssi) + " dBm" : "—";
    $("dFanThresh").textContent = isValidNum(state.fanThresh) ? state.fanThresh.toFixed(1) + " °C" : "—";
    $("dMotTimeout").textContent = isValidNum(state.motionTimeout) ? Math.round(state.motionTimeout) + " s" : "—";

    const autoOn = state.autoMode === true;
    $("autoToggle").setAttribute("aria-pressed", String(autoOn));
    $("autoStateTag").textContent = state.autoMode === null ? "—" : (autoOn ? "ON · Auto" : "OFF · Manual");
    if (state.uptime !== null) {
      $("footLeft").textContent = `ESPHome 2026.6.5 · ${fmtUptime(state.uptime)}`;
    }
  }

  function renderTimers(forceRebuild = false) {
    const strip = $("timersStrip");
    const list = $("timersList");
    const elapsed = state.timersSyncedAt ? Math.floor((Date.now() - state.timersSyncedAt) / 1000) : 0;
    const active = state.timers
      .map((t) => ({ ch: t.ch, act: t.act, rem: Math.max(0, t.rem - elapsed) }))
      .filter((t) => t.ch >= 1 && t.ch <= 8 && t.rem > 0);
    strip.classList.toggle("show", active.length > 0);
    const cancelAllBtn = $("cancelAllTimersBtn");
    cancelAllBtn.style.display = active.length > 1 ? "inline" : "none";
    cancelAllBtn.disabled = state.timersBusy;

    const sig = active.map((t) => `${t.ch}:${t.act}:${state.names[t.ch - 1] || ""}`).join("|") + `:${state.timersBusy}`;
    if (!forceRebuild && sig === state.timerSig && list.children.length === active.length) {
      for (let i = 0; i < active.length; i++) {
        const t = active[i];
        const name = state.names[t.ch - 1] || RELAY_NAMES[t.ch - 1];
        const actWord = t.act === 1 ? "ON" : "OFF";
        const span = list.children[i].querySelector(".timer-text");
        if (span) span.textContent = `${name} ${actWord} in ${fmtClock(t.rem)}`;
      }
      return;
    }

    state.timerSig = sig;
    list.textContent = "";
    for (const t of active) {
      const row = el("div", "timer-row");
      const name = state.names[t.ch - 1] || RELAY_NAMES[t.ch - 1];
      const actWord = t.act === 1 ? "ON" : "OFF";
      const txt = el("span", "timer-text", `${name} ${actWord} in ${fmtClock(t.rem)}`);
      const btn = el("button", "timer-cancel-btn", state.timersBusy ? "…" : "Cancel");
      btn.type = "button";
      btn.disabled = state.timersBusy;
      btn.addEventListener("click", async () => {
        const res = await cancelTimerCmd(t.ch);
        if (!res.ok) showError(res.error);
      });
      row.append(txt, btn);
      list.appendChild(row);
    }
  }

  function renderPlate() {
    const plate = $("switchPlate");
    plate.textContent = "";
    const onCount = state.relays.filter((v) => v === true).length;
    $("activeCount").textContent = `${onCount} / 8 ON`;
    $("editHint").classList.toggle("show", state.editing);
    $("editNamesBtn").classList.toggle("active", state.editing);
    $("editNamesBtn").textContent = state.editing ? "Done" : "Rename";

    for (let i = 0; i < 8; i++) {
      const isOn = state.relays[i] === true;
      const isUnknown = state.relays[i] === null;
      const tile = el(state.editing ? "div" : "button", "sw-tile" + (isOn ? " on" : "") + (state.busy[i] ? " busy" : ""));
      if (!state.editing) {
        tile.type = "button";
        tile.disabled = state.busy[i];
        tile.addEventListener("click", () => toggleRelay(i));
      }

      const top = el("div", "sw-top");
      top.append(el("span", "sw-ch", String(i + 1).padStart(2, "0")), el("span", "led"));
      const mid = el("div", "sw-mid");

      if (state.editing) {
        const inp = document.createElement("input");
        inp.className = "sw-rename-input";
        inp.value = state.names[i];
        inp.maxLength = 22;
        inp.setAttribute("aria-label", `Name for switch ${i + 1}`);
        inp.addEventListener("input", () => {
          state.names[i] = inp.value.trim().slice(0, 22) || DEFAULT_NAMES[i];
          saveNames();
          renderTimers();
        });
        mid.appendChild(inp);
      } else {
        const nm = el("span", "sw-name", state.names[i]);
        const st = el("span", "sw-state", state.busy[i] ? "…" : (isUnknown ? "—" : (isOn ? "ON" : "OFF")));
        mid.append(nm, st);
      }
      tile.append(top, mid);
      plate.appendChild(tile);
    }
  }

  async function apiFetch(path, options = {}) {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), CMD_TIMEOUT_MS);
    try {
      const res = await fetch(path, {
        ...options,
        credentials: "same-origin",
        signal: ctrl.signal,
      });
      if (!res.ok) {
        if (res.status === 401) {
          throw new Error("Login required. Refresh the page to sign in again.");
        }
        throw new Error(`Node returned HTTP ${res.status}.`);
      }
      return res;
    } catch (err) {
      if (err && err.name === "AbortError") {
        throw new Error("Request timed out. Check Wi-Fi connection to the node.");
      }
      throw new Error(err && err.message ? err.message : "Network error reaching node.");
    } finally {
      clearTimeout(timer);
    }
  }

  async function switchCmd(entityName, action, label) {
    const url = `/switch/${encodeURIComponent(entityName)}/${action}`;
    try {
      await apiFetch(url, { method: "POST", body: "" });
      clearError();
      return { ok: true };
    } catch (err) {
      const message = `Could not ${action.replace("_", " ")} ${label}: ${err.message}`;
      showError(message);
      return { ok: false, error: message };
    }
  }

  async function setNumberRaw(entityName, value) {
    return apiFetch(`/number/${encodeURIComponent(entityName)}/set?value=${encodeURIComponent(value)}`, {
      method: "POST",
      body: "",
    });
  }

  function setTimerCmd(target, action, seconds) {
    return runTimerOp(async () => {
      state.timersBusy = true;
      renderTimers(true);
      try {
        await setNumberRaw("Timer Target", target);
        await setNumberRaw("Timer Action", action);
        await setNumberRaw("Timer Seconds", seconds);
        await sleep(45);
        await apiFetch("/button/Timer%20Apply/press", { method: "POST", body: "" });
        clearError();
        return { ok: true };
      } catch (err) {
        const message = `Could not set timer: ${err.message}`;
        showError(message);
        return { ok: false, error: message };
      } finally {
        state.timersBusy = false;
        renderTimers(true);
      }
    });
  }

  function cancelTimerCmd(target) {
    return runTimerOp(async () => {
      state.timersBusy = true;
      renderTimers(true);
      try {
        await setNumberRaw("Timer Target", target);
        await setNumberRaw("Timer Seconds", 0);
        await sleep(45);
        await apiFetch("/button/Timer%20Apply/press", { method: "POST", body: "" });
        clearError();
        return { ok: true };
      } catch (err) {
        const message = `Could not cancel timer: ${err.message}`;
        showError(message);
        return { ok: false, error: message };
      } finally {
        state.timersBusy = false;
        renderTimers(true);
      }
    });
  }

  function cancelAllTimersCmd() {
    return runTimerOp(async () => {
      state.timersBusy = true;
      renderTimers(true);
      try {
        await apiFetch("/button/Timer%20Cancel%20All/press", { method: "POST", body: "" });
        clearError();
        return { ok: true };
      } catch (err) {
        const message = `Could not cancel timers: ${err.message}`;
        showError(message);
        return { ok: false, error: message };
      } finally {
        state.timersBusy = false;
        renderTimers(true);
      }
    });
  }

  function setMasterBusy(busy) {
    state.allBusy = busy;
    $("allOffBtn").disabled = busy;
    $("allOnBtn").disabled = busy;
    $("allOnYes").disabled = busy;
  }

  async function toggleRelay(i) {
    if (state.busy[i]) return;
    state.busy[i] = true;
    renderPlate();
    const action = state.relays[i] === true ? "turn_off" : "turn_on";
    const res = await switchCmd(RELAY_NAMES[i], action, state.names[i]);
    if (res.ok) {
      state.relays[i] = action === "turn_on";
      state.juneMemory.lastRelays = [i];
      state.juneMemory.lastAction = action;
    }
    state.busy[i] = false;
    renderPlate();
  }

  async function setAllRelays(turnOn, fromRoomPlate = false) {
    if (state.allBusy) return { ok: false, failed: [], message: "Another all-switch command is already running." };
    setMasterBusy(true);
    const action = turnOn ? "turn_on" : "turn_off";
    const succeeded = [];
    const failed = [];
    let abortMsg = "";
    try {
      for (let i = 0; i < 8; i++) {
        state.busy[i] = true;
        renderPlate();
        const res = await switchCmd(RELAY_NAMES[i], action, state.names[i]);
        state.busy[i] = false;
        if (res.ok) {
          state.relays[i] = turnOn;
          succeeded.push(state.names[i]);
        } else {
          failed.push(state.names[i]);
          // Fail fast on unreachable/timeout/401 instead of stalling 40s
          if (/timed out|Network error|Login required/i.test(res.error || "")) {
            abortMsg = res.error;
            for (let j = i + 1; j < 8; j++) failed.push(state.names[j]);
            break;
          }
        }
      }
      if (fromRoomPlate && succeeded.length > 0 && failed.length === 0) {
        state.juneMemory.lastRelays = [0, 1, 2, 3, 4, 5, 6, 7];
        state.juneMemory.lastAction = turnOn ? "all_on" : "all_off";
      }
    } finally {
      setMasterBusy(false);
      renderPlate();
    }
    if (failed.length) {
      const msg = abortMsg
        ? (succeeded.length
            ? `Turned ${turnOn ? "on" : "off"} ${succeeded.join(", ")}, then stopped. ${abortMsg}`
            : abortMsg)
        : `Turned ${turnOn ? "on" : "off"} ${succeeded.length} switches. Failed: ${failed.join(", ")}.`;
      showError(msg);
      return { ok: false, succeeded, failed, message: msg };
    }
    return { ok: true, succeeded, failed: [] };
  }

  async function adjustNumber(entityName, current, delta, minV, maxV) {
    const base = isValidNum(current) ? current : (entityName === "Fan Temp Threshold" ? 28.0 : 60);
    const next = Math.min(maxV, Math.max(minV, Math.round((base + delta) * 10) / 10));
    try {
      await setNumberRaw(entityName, next);
      if (entityName === "Fan Temp Threshold") state.fanThresh = next;
      if (entityName === "Motion Light Timeout") state.motionTimeout = next;
      clearError();
      renderTelemetry();
    } catch (err) {
      showError(`Could not update ${entityName}: ${err.message}`);
    }
  }

  function applyEntityState(msg) {
    state.gotAnyState = true;
    state.lastSeen = Date.now();
    const id = msg.name_id || msg.id || "";
    const val = msg.value;
    const rawState = msg.state;
    const num = typeof val === "number" ? val : parseFloat(rawState);

    if (id.startsWith("switch/Relay ")) {
      const idx = parseInt(id.slice("switch/Relay ".length), 10) - 1;
      if (idx >= 0 && idx < 8) {
        state.relays[idx] = Boolean(val);
        // Never wipe focus mid-rename; plate re-renders when user clicks Done
        if (!state.editing) renderPlate();
        return;
      }
    }
    if (id === "text_sensor/Active Timers") {
      try {
        const parsed = JSON.parse(typeof rawState === "string" && rawState ? rawState : (val || "[]"));
        if (Array.isArray(parsed)) {
          state.timers = parsed.filter(
            (t) => t && typeof t === "object" && Number.isFinite(t.ch) && Number.isFinite(t.act) && Number.isFinite(t.rem)
          );
          state.timersSyncedAt = Date.now();
          renderTimers(true);
        }
      } catch {}
      return;
    }
    if (id === "switch/Auto Mode") {
      state.autoMode = Boolean(val);
    } else if (id === "sensor/Room Temperature") {
      state.temp = Number.isFinite(num) ? num : null;
    } else if (id === "sensor/Room Humidity") {
      state.hum = Number.isFinite(num) ? num : null;
    } else if (id === "sensor/Room Pressure") {
      state.press = Number.isFinite(num) ? num : null;
    } else if (id === "sensor/MQ-2 Voltage") {
      state.mq2 = Number.isFinite(num) ? num : null;
    } else if (id === "sensor/WiFi Signal") {
      state.rssi = Number.isFinite(num) ? num : null;
    } else if (id === "binary_sensor/Motion") {
      state.motion = Boolean(val);
    } else if (id === "binary_sensor/BME280 Connected") {
      state.bmeConnected = Boolean(val);
    } else if (id === "binary_sensor/MCP23017 Connected") {
      state.mcpConnected = Boolean(val);
    } else if (id === "number/Fan Temp Threshold") {
      state.fanThresh = Number.isFinite(num) ? num : null;
    } else if (id === "number/Motion Light Timeout") {
      state.motionTimeout = Number.isFinite(num) ? num : null;
    }
    renderTelemetry();
  }

  function startSSE() {
    if (!("EventSource" in window)) {
      setConn("offline", "No SSE");
      sequentialFallbackRefresh();
      setInterval(sequentialFallbackRefresh, 10000);
      return;
    }
    const es = new EventSource("/events");
    es.addEventListener("ping", (ev) => {
      state.lastSeen = Date.now();
      setConn("live", "Live · SSE");
      try {
        const d = JSON.parse(ev.data);
        if (d.title) $("roomTag").textContent = d.title.replace(/^Ryvo\s+/i, "") || d.title;
        if (typeof d.uptime === "number") state.uptime = d.uptime;
        renderTelemetry();
      } catch {}
    });
    es.addEventListener("state", (ev) => {
      setConn("live", "Live · SSE");
      try {
        applyEntityState(JSON.parse(ev.data));
      } catch {}
    });
    es.onerror = () => {
      setConn("offline", "Reconnecting…");
    };
  }

  async function sequentialFallbackRefresh() {
    const items = [
      ...RELAY_NAMES.map((n) => ["switch", n]),
      ["switch", "Auto Mode"],
      ["text_sensor", "Active Timers"],
      ["binary_sensor", "BME280 Connected"],
      ["binary_sensor", "MCP23017 Connected"],
      ["binary_sensor", "Motion"],
      ["sensor", "Room Temperature"],
      ["sensor", "Room Humidity"],
      ["sensor", "Room Pressure"],
      ["sensor", "MQ-2 Voltage"],
      ["sensor", "WiFi Signal"],
      ["number", "Fan Temp Threshold"],
      ["number", "Motion Light Timeout"],
    ];
    for (const [dom, name] of items) {
      try {
        const r = await apiFetch(`/${dom}/${encodeURIComponent(name)}`);
        const d = await r.json();
        applyEntityState({ ...d, name_id: `${dom}/${name}` });
      } catch {
        setConn("offline", "Offline");
        return;
      }
    }
    setConn("live", "Live · Polled");
  }

  // Voice UI
  function updateMuteBtn() {
    const muted = voice.getPrefs().muted;
    $("ttsBtn").textContent = muted ? "Muted" : "Sound ON";
    $("ttsBtn").classList.toggle("active", !muted);
  }

  function populateVoices() {
    const sel = $("voiceSelect");
    const note = $("voiceNote");
    if (!voice.isSupported()) {
      sel.disabled = true;
      $("previewVoiceBtn").disabled = true;
      note.textContent = "Speech playback is not supported in this browser.";
      return;
    }
    const list = voice.getVoices();
    const selected = voice.getSelectedVoice();
    sel.textContent = "";
    if (!list.length) {
      const opt = document.createElement("option");
      opt.value = "";
      opt.textContent = "Loading phone voices…";
      sel.appendChild(opt);
      note.textContent = "Waiting for your browser to list installed voices.";
      return;
    }
    sel.disabled = false;
    $("previewVoiceBtn").disabled = false;
    for (const v of list) {
      const opt = document.createElement("option");
      opt.value = v.voiceURI;
      const tags = [];
      if (v.isEnIn) tags.push("en-IN");
      else if (v.lang) tags.push(v.lang);
      if (v.isNatural) tags.push("Natural");
      opt.textContent = `${v.name} (${tags.join(" · ")})`;
      if (selected && v.voiceURI === selected.voiceURI) opt.selected = true;
      sel.appendChild(opt);
    }
    note.textContent = selected && selected.isEnIn
      ? `Using Indian English voice: ${selected.name}. Saved on this phone.`
      : "No en-IN voice found yet. Pick any voice above; saved on this phone.";
  }

  function syncVoiceControls() {
    const prefs = voice.getPrefs();
    $("rateSlider").value = String(prefs.rate);
    $("rateReadout").textContent = prefs.rate.toFixed(2) + "×";
    $("pitchSlider").value = String(prefs.pitch);
    $("pitchReadout").textContent = prefs.pitch.toFixed(2);
    updateMuteBtn();
    populateVoices();
  }

  // JUNE Dialogue
  function addMsg(role, text, confirmLabel = "") {
    const box = el("div", "msg " + role);
    box.appendChild(el("div", "", text));
    if (confirmLabel) {
      const row = el("div", "msg-confirm-row");
      const y = el("button", "btn-solid-accent", confirmLabel);
      const n = el("button", "btn-ghost", "Cancel");
      y.type = "button";
      n.type = "button";
      const disable = () => { y.disabled = true; n.disabled = true; row.style.opacity = "0.45"; };
      y.addEventListener("click", () => {
        disable();
        handleJune("yes", true);
      });
      n.addEventListener("click", () => {
        disable();
        handleJune("cancel", true);
      });
      row.append(y, n);
      box.appendChild(row);
    }
    $("chatLog").appendChild(box);
    $("chatLog").scrollTop = $("chatLog").scrollHeight;
    if (role === "bot") voice.speak(text);
  }

  function currentTimers() {
    const elapsed = state.timersSyncedAt ? Math.floor((Date.now() - state.timersSyncedAt) / 1000) : 0;
    return state.timers
      .map((t) => ({ ch: t.ch, act: t.act, rem: Math.max(0, t.rem - elapsed) }))
      .filter((t) => t.ch >= 1 && t.ch <= 8 && t.rem > 0);
  }

  function buildNluCtx() {
    return {
      names: state.names,
      relays: state.relays,
      autoMode: state.autoMode,
      bmeConnected: state.bmeConnected,
      mcpConnected: state.mcpConnected,
      temp: state.temp,
      hum: state.hum,
      press: state.press,
      mq2: state.mq2,
      motion: state.motion,
      rssi: state.rssi,
      timers: currentTimers(),
      memory: state.juneMemory,
      now: new Date(),
    };
  }

  async function executeActions(actions) {
    const succeeded = [];
    const failed = [];
    const okRelays = [];
    for (const a of actions) {
      if (a.type === "switch") {
        state.busy[a.idx] = true;
        if (!state.editing) renderPlate();
        const r = await switchCmd(RELAY_NAMES[a.idx], a.action, state.names[a.idx]);
        if (r.ok) {
          if (a.action === "toggle") {
            if (state.relays[a.idx] === null) {
              try {
                const fr = await apiFetch(`/switch/${encodeURIComponent(RELAY_NAMES[a.idx])}`);
                const fd = await fr.json();
                state.relays[a.idx] = Boolean(fd.value);
              } catch {}
            } else {
              state.relays[a.idx] = !state.relays[a.idx];
            }
          } else {
            state.relays[a.idx] = a.action === "turn_on";
          }
          succeeded.push(state.names[a.idx]);
          okRelays.push(a.idx);
        } else {
          failed.push(r.error);
        }
        state.busy[a.idx] = false;
        if (!state.editing) renderPlate();
      } else if (a.type === "all_switches") {
        const r = await setAllRelays(a.action === "turn_on", false);
        if (r.ok) succeeded.push("all switches");
        else failed.push(r.message);
      } else if (a.type === "auto_mode") {
        const r = await switchCmd("Auto Mode", a.action, "Auto Mode");
        if (r.ok) {
          if (a.action === "toggle") {
            if (state.autoMode === null) {
              try {
                const fr = await apiFetch(`/switch/${encodeURIComponent("Auto Mode")}`);
                const fd = await fr.json();
                state.autoMode = Boolean(fd.value);
              } catch {}
            } else {
              state.autoMode = !state.autoMode;
            }
          } else {
            state.autoMode = a.action === "turn_on";
          }
          succeeded.push("Auto Mode");
          renderTelemetry();
        } else {
          failed.push(r.error);
        }
      } else if (a.type === "timer_set") {
        const r = await setTimerCmd(a.target, a.action, a.seconds);
        if (r.ok) succeeded.push("timer");
        else failed.push(r.error);
      } else if (a.type === "timer_cancel") {
        const r = await cancelTimerCmd(a.target);
        if (r.ok) succeeded.push("timer cancel");
        else failed.push(r.error);
      } else if (a.type === "timer_cancel_all") {
        const r = await cancelAllTimersCmd();
        if (r.ok) succeeded.push("cancel all timers");
        else failed.push(r.error);
      }
    }
    return { succeeded, failed, okRelays };
  }

  async function handleJune(raw, fromConfirmBtn = false) {
    const msg = String(raw || "").trim().slice(0, 320);
    if (!msg) return;
    // Always stop ongoing speech and disable any prior confirmation buttons
    voice.stop();
    disableAllConfirmButtons();
    if (!fromConfirmBtn) addMsg("user", msg);

    const prevMemory = state.juneMemory;
    const out = NLU.process(msg, buildNluCtx());

    if (out.actions && out.actions.length > 0) {
      const { succeeded, failed, okRelays } = await executeActions(out.actions);
      if (failed.length > 0) {
        if (succeeded.length > 0) {
          state.juneMemory = {
            ...out.memory,
            lastRelays: okRelays.length ? okRelays : prevMemory.lastRelays,
          };
          addMsg("bot", `Done for ${succeeded.join(", ")}. Something else failed. ${failed[0]}`);
        } else {
          // Preserve prior context memory if nothing actually succeeded
          state.juneMemory = { ...prevMemory, pendingConfirm: null };
          addMsg("bot", `Nothing changed. ${failed[0]}`);
        }
        return;
      }
    }
    state.juneMemory = out.memory;
    addMsg("bot", out.reply, out.needsConfirmation ? (out.confirmLabel || "Confirm All On") : "");
  }

  function setupMic() {
    const SpeechRec = window.SpeechRecognition || window.webkitSpeechRecognition;
    if (!window.isSecureContext || !SpeechRec) return;
    const micBtn = $("micBtn");
    micBtn.classList.remove("hidden");
    $("micHint").textContent = "Tap Mic or use your phone keyboard mic button for voice typing.";
    const rec = new SpeechRec();
    rec.lang = "en-IN";
    rec.interimResults = false;
    rec.maxAlternatives = 1;
    let listening = false;
    rec.onstart = () => { voice.stop(); listening = true; micBtn.classList.add("listening"); micBtn.textContent = "Stop"; };
    rec.onend = () => { listening = false; micBtn.classList.remove("listening"); micBtn.textContent = "Mic"; };
    rec.onerror = (ev) => {
      $("micHint").textContent = `Mic unavailable (${ev.error}). Use your phone keyboard mic button.`;
    };
    rec.onresult = (ev) => {
      const tr = ev.results && ev.results[0] && ev.results[0][0] ? ev.results[0][0].transcript : "";
      if (tr) handleJune(tr);
    };
    micBtn.addEventListener("click", () => {
      if (listening) rec.stop();
      else {
        try {
          rec.start();
        } catch {}
      }
    });
  }

  function wireEvents() {
    $("themeBtn").addEventListener("click", () => setTheme(state.theme === "light" ? "dark" : "light"));
    $("editNamesBtn").addEventListener("click", () => {
      state.editing = !state.editing;
      renderPlate();
    });
    $("resetNamesBtn").addEventListener("click", () => {
      state.names = [...DEFAULT_NAMES];
      saveNames();
      renderPlate();
      renderTimers();
    });
    $("autoToggle").addEventListener("click", async () => {
      const action = state.autoMode === true ? "turn_off" : "turn_on";
      const res = await switchCmd("Auto Mode", action, "Auto Mode");
      if (res.ok) {
        state.autoMode = action === "turn_on";
        renderTelemetry();
      }
    });
    $("cancelAllTimersBtn").addEventListener("click", async () => {
      const res = await cancelAllTimersCmd();
      if (!res.ok) showError(res.error);
    });
    $("detailsToggle").addEventListener("click", () => {
      const open = $("detailsBody").classList.toggle("open");
      $("detailsArrow").textContent = open ? "−" : "+";
    });
    $("allOffBtn").addEventListener("click", () => {
      $("allOnConfirm").classList.remove("show");
      setAllRelays(false, true);
    });
    $("allOnBtn").addEventListener("click", () => $("allOnConfirm").classList.add("show"));
    $("allOnCancel").addEventListener("click", () => $("allOnConfirm").classList.remove("show"));
    $("allOnYes").addEventListener("click", () => {
      $("allOnConfirm").classList.remove("show");
      setAllRelays(true, true);
    });
    $("errClose").addEventListener("click", clearError);
    $("authBtn").addEventListener("click", () => {
      setView("june");
      addMsg("bot", "Login is enforced on the ESP32 using HTTP Basic Auth for the page, scripts, live events, timers, and all switch commands.");
    });

    // Voice controls
    $("voiceSettingsBtn").addEventListener("click", () => {
      const open = $("voiceDrawer").classList.toggle("open");
      $("voiceSettingsBtn").classList.toggle("active", open);
      $("voiceSettingsBtn").setAttribute("aria-expanded", String(open));
      if (open) populateVoices();
    });
    $("ttsBtn").addEventListener("click", () => {
      const nextMuted = !voice.getPrefs().muted;
      voice.setPrefs({ muted: nextMuted });
      updateMuteBtn();
    });
    $("voiceSelect").addEventListener("change", () => {
      voice.setPrefs({ voiceURI: $("voiceSelect").value });
      populateVoices();
    });
    $("rateSlider").addEventListener("input", () => {
      const r = Number($("rateSlider").value);
      $("rateReadout").textContent = r.toFixed(2) + "×";
      voice.setPrefs({ rate: r });
    });
    $("pitchSlider").addEventListener("input", () => {
      const p = Number($("pitchSlider").value);
      $("pitchReadout").textContent = p.toFixed(2);
      voice.setPrefs({ pitch: p });
    });
    $("previewVoiceBtn").addEventListener("click", () => voice.preview());
    $("stopSpeechBtn").addEventListener("click", () => voice.stop());

    voice.onVoicesChange(populateVoices);

    $("chatSend").addEventListener("click", () => {
      const v = $("chatInput").value;
      $("chatInput").value = "";
      handleJune(v);
    });
    $("chatInput").addEventListener("keydown", (e) => {
      if (e.key === "Enter") {
        e.preventDefault();
        const v = $("chatInput").value;
        $("chatInput").value = "";
        handleJune(v);
      }
    });

    function setView(v) {
      state.view = v;
      $("tabRoom").classList.toggle("active", v === "room");
      $("tabJune").classList.toggle("active", v === "june");
      $("roomPane").classList.toggle("hidden-pane", v !== "room");
      $("junePane").classList.toggle("hidden-pane", v !== "june");
    }
    $("tabRoom").addEventListener("click", () => setView("room"));
    $("tabJune").addEventListener("click", () => setView("june"));
  }

  function start() {
    buildUI();
    setTheme(state.theme);
    syncVoiceControls();
    renderTelemetry();
    renderPlate();
    renderTimers();
    wireEvents();
    setupMic();
    addMsg("bot", "Hi, I'm June. I run right here from your ESP32 with no PC needed. Ask me to switch things, set a timer, or check the time.");
    startSSE();

    setTimeout(() => {
      if (!state.gotAnyState) sequentialFallbackRefresh();
    }, 4000);

    // Smooth 1s countdown display for active ESP32 timers (synced every 5s via SSE)
    setInterval(() => {
      if (state.timers.length > 0) renderTimers();
    }, 1000);

    setInterval(() => {
      if (state.lastSeen && Date.now() - state.lastSeen > 30000) {
        setConn("offline", "Connection lost");
      }
    }, 5000);
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", start);
  } else {
    start();
  }
})();

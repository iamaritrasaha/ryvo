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
let actions=[],rep=[],needsConfirmation=false,confirmLabel="",fbHit=false;
const add=o=>actions.push(o),say=s=>rep.push(s),tNm=ch=>ch===9?"all switches":ns[ch-1],P=(k,v)=>say(pick(mem,k,v));
const sw=(i,a)=>add({type:"switch",idx:i,action:a}),aSw=a=>add({type:"all_switches",action:a}),tc=t=>add({type:"timer_cancel",target:t}),ts=(t,a,s)=>add({type:"timer_set",target:t,action:a,seconds:s});
const sL=(xs,a)=>{mem.lastRelays=[...xs];mem.lastAction=a},sT=xs=>mem.lastTimerRelays=xs,done=(r,h=true)=>({reply:r||rep.join(" "),actions,needsConfirmation,confirmLabel,memory:mem,handled:h});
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
P("fb");fbHit=true;
}
const t1=a=>a.type==="switch"&&(a.action==="turn_on"||(a.action==="toggle"&&rl[a.idx]!==true));
if(Object.keys(neg).length&&sitU.length){const sup=sitU.filter(u=>neg[u.idx]);if(sup.length){actions=actions.filter(a=>!(a.type==="switch"&&neg[a.idx]&&sup.some(u=>u.idx===a.idx&&u.action===a.action)));sup.forEach(u=>rep[u.repIdx]=`Leaving ${ns[u.idx]} alone.`);mem.lastRelays=mem.lastRelays.filter(x=>!neg[x])}}
const tmOn=actions.filter(a=>a.type==="timer_set"&&a.action===1),tmSet=new Set();tmOn.forEach(a=>a.target===9?ALL.forEach(x=>tmSet.add(x)):tmSet.add(a.target-1));
if(needsConfirmation){actions=[];const p=mem.pendingConfirm;rep=[p&&p.type==="timer_all_on"?`Confirm all eight on in ${formatDuration(p.seconds)}?`:pick(mem,"askOn")]}else if(new Set(actions.filter(t1).map(a=>a.idx)).size===8){actions=[];rep=[askAll("all_on")]}else if(tmSet.size===8){actions=[];rep=[askAll("timer_all_on",tmOn[0].seconds)]}
return done(undefined,!(fbHit&&rep.length===1&&!actions.length&&!needsConfirmation));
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

/* --- ryvo_gemini.js --- */
((G) => {
  "use strict";

  const KEY_STORE = "ryvo_gemini_key";
  const MODEL_STORE = "ryvo_gemini_model";
  const DEFAULT_MODEL = "gemini-3.1-flash-lite";
  const BASE_URL = "https://generativelanguage.googleapis.com/v1beta/models";
  const TIMEOUT_MS = 12000;
  const MAX_HISTORY = 6; // 3 user/assistant turns
  const MAX_HIST_CHARS = 360;
  const MAX_TOOL_CALLS = 8;
  const MAX_TOOL_ROUNDS = 2;

  const ALLOWED_TOOLS = Object.freeze([
    "set_switch",
    "all_off",
    "get_status",
    "set_timer",
    "cancel_timer",
  ]);

  const TOOL_DECLARATIONS = Object.freeze([
    {
      name: "set_switch",
      description:
        "Turn a single room switch (channel 1 to 8) on or off. Never use this to turn all 8 switches on at once without user confirmation.",
      parameters: {
        type: "OBJECT",
        properties: {
          channel: {
            type: "INTEGER",
            description: "Switch channel number from 1 to 8.",
          },
          state: {
            type: "STRING",
            enum: ["on", "off"],
            description: "Target switch state: 'on' or 'off'.",
          },
        },
        required: ["channel", "state"],
      },
    },
    {
      name: "all_off",
      description: "Turn off all 8 room switches immediately.",
      parameters: {
        type: "OBJECT",
        properties: {},
      },
    },
    {
      name: "get_status",
      description:
        "Read current room switch states, sensor availability, auto mode, and active ESP32 timers.",
      parameters: {
        type: "OBJECT",
        properties: {},
      },
    },
    {
      name: "set_timer",
      description:
        "Schedule an ESP32 countdown timer (1 to 86400 seconds) to turn a switch or all switches on or off. Target 9 means all 8 switches.",
      parameters: {
        type: "OBJECT",
        properties: {
          target: {
            type: "INTEGER",
            description: "1 to 8 for a single switch, or 9 for all 8 switches.",
          },
          state: {
            type: "STRING",
            enum: ["on", "off"],
            description: "State to apply when the countdown ends: 'on' or 'off'.",
          },
          seconds: {
            type: "INTEGER",
            description: "Countdown duration in whole seconds (1 to 86400).",
          },
        },
        required: ["target", "state", "seconds"],
      },
    },
    {
      name: "cancel_timer",
      description: "Cancel a single switch timer (1 to 8) or all active timers (9).",
      parameters: {
        type: "OBJECT",
        properties: {
          target: {
            type: "INTEGER",
            description: "1 to 8 for a single switch timer, or 9 to cancel all timers.",
          },
        },
        required: ["target"],
      },
    },
  ]);

  function isPlainObj(v) {
    return !!(v && typeof v === "object" && !Array.isArray(v));
  }

  function isIntInRange(v, lo, hi) {
    return typeof v === "number" && Number.isInteger(v) && v >= lo && v <= hi;
  }

  function hasOnlyKeys(obj, allowed) {
    return Object.keys(obj).every((k) => allowed.includes(k));
  }

  function validateToolCall(call) {
    if (!isPlainObj(call) || typeof call.name !== "string") {
      return { ok: false, error: "Malformed tool call." };
    }
    const name = call.name;
    if (!ALLOWED_TOOLS.includes(name)) {
      return { ok: false, error: `Tool '${name}' is not permitted.` };
    }
    const args = call.args === undefined ? {} : call.args;
    if (!isPlainObj(args)) {
      return { ok: false, error: "Tool arguments must be an object." };
    }

    if (name === "set_switch") {
      if (!hasOnlyKeys(args, ["channel", "state"])) {
        return { ok: false, error: "Unexpected arguments for set_switch." };
      }
      if (!isIntInRange(args.channel, 1, 8)) {
        return { ok: false, error: "channel must be an integer from 1 to 8." };
      }
      if (args.state !== "on" && args.state !== "off") {
        return { ok: false, error: "state must be 'on' or 'off'." };
      }
      return {
        ok: true,
        call: { name, args: { channel: args.channel, state: args.state } },
      };
    }

    if (name === "all_off") {
      if (!hasOnlyKeys(args, [])) {
        return { ok: false, error: "all_off takes no arguments." };
      }
      return { ok: true, call: { name, args: {} } };
    }

    if (name === "get_status") {
      if (!hasOnlyKeys(args, [])) {
        return { ok: false, error: "get_status takes no arguments." };
      }
      return { ok: true, call: { name, args: {} } };
    }

    if (name === "set_timer") {
      if (!hasOnlyKeys(args, ["target", "state", "seconds"])) {
        return { ok: false, error: "Unexpected arguments for set_timer." };
      }
      if (!isIntInRange(args.target, 1, 9)) {
        return { ok: false, error: "target must be an integer from 1 to 9." };
      }
      if (args.state !== "on" && args.state !== "off") {
        return { ok: false, error: "state must be 'on' or 'off'." };
      }
      if (!isIntInRange(args.seconds, 1, 86400)) {
        return { ok: false, error: "seconds must be an integer from 1 to 86400." };
      }
      if (args.target === 9 && args.state === "on") {
        return {
          ok: false,
          needsConfirmation: { type: "timer_all_on", seconds: args.seconds },
          error: "Turning all 8 switches on requires on-screen user confirmation.",
        };
      }
      return {
        ok: true,
        call: {
          name,
          args: { target: args.target, state: args.state, seconds: args.seconds },
        },
      };
    }

    if (name === "cancel_timer") {
      if (!hasOnlyKeys(args, ["target"])) {
        return { ok: false, error: "Unexpected arguments for cancel_timer." };
      }
      if (!isIntInRange(args.target, 1, 9)) {
        return { ok: false, error: "target must be an integer from 1 to 9." };
      }
      return { ok: true, call: { name, args: { target: args.target } } };
    }

    return { ok: false, error: "Tool not permitted." };
  }

  function validateToolBatch(rawCalls) {
    if (!Array.isArray(rawCalls)) {
      return { ok: false, validCalls: [], rejected: [], needsConfirmation: null };
    }
    if (rawCalls.length > MAX_TOOL_CALLS) {
      return {
        ok: false,
        validCalls: [],
        rejected: [{ name: "batch", error: `Too many tool calls (max ${MAX_TOOL_CALLS}).` }],
        needsConfirmation: null,
      };
    }

    const validCalls = [];
    const rejected = [];
    let needsConfirmation = null;

    for (const c of rawCalls) {
      const res = validateToolCall(c);
      if (res.ok) {
        validCalls.push(res.call);
      } else {
        rejected.push({ name: c && c.name ? String(c.name) : "unknown", error: res.error });
        if (res.needsConfirmation && !needsConfirmation) {
          needsConfirmation = res.needsConfirmation;
        }
      }
    }

    // Batch-level safety gate: block turning all 8 switches ON via 8 individual calls
    const onSet = new Set();
    for (const vc of validCalls) {
      if (vc.name === "set_switch" && vc.args.state === "on") {
        onSet.add(vc.args.channel);
      }
    }
    if (onSet.size === 8) {
      needsConfirmation = { type: "all_on" };
      const kept = validCalls.filter((vc) => !(vc.name === "set_switch" && vc.args.state === "on"));
      return {
        ok: false,
        validCalls: kept,
        rejected: [
          ...rejected,
          { name: "all_on_gate", error: "Turning all 8 switches on requires on-screen user confirmation." },
        ],
        needsConfirmation,
      };
    }

    // Batch-level safety gate: block scheduling all 8 switches ON via 8 timer calls
    const tmOn = validCalls.filter((vc) => vc.name === "set_timer" && vc.args.state === "on");
    const tmSet = new Set();
    for (const vc of tmOn) {
      if (vc.args.target === 9) {
        for (let ch = 1; ch <= 8; ch++) tmSet.add(ch);
      } else {
        tmSet.add(vc.args.target);
      }
    }
    if (tmSet.size === 8) {
      needsConfirmation = { type: "timer_all_on", seconds: tmOn[0].args.seconds };
      const kept = validCalls.filter((vc) => !(vc.name === "set_timer" && vc.args.state === "on"));
      return {
        ok: false,
        validCalls: kept,
        rejected: [
          ...rejected,
          { name: "timer_all_on_gate", error: "Scheduling all 8 switches on requires on-screen user confirmation." },
        ],
        needsConfirmation,
      };
    }

    return { ok: rejected.length === 0 && !needsConfirmation, validCalls, rejected, needsConfirmation };
  }

  function sanitizeModelId(raw) {
    const s = String(raw || "").trim();
    return /^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$/.test(s) ? s : DEFAULT_MODEL;
  }

  function safeStorageCall(fn) {
    try {
      return fn();
    } catch {
      return undefined;
    }
  }

  function buildSystemInstruction(ctx) {
    const names = Array.isArray(ctx && ctx.names) ? ctx.names : [];
    const mapping = names.map((n, i) => `Channel ${i + 1}: ${String(n || "").slice(0, 22)}`).join(", ");
    const nowStr = ctx && ctx.now instanceof Date ? ctx.now.toString() : "";
    return [
      "You are June, a warm, brief, natural room assistant.",
      "Reply in 1 to 3 short plain sentences. Never use emojis, markdown, asterisks, or bullet lists because your replies are read aloud.",
      "You can chat naturally about anything.",
      "For room control, you only have the declared functions: set_switch (1-8), all_off, get_status, set_timer, cancel_timer.",
      "Never claim to have changed a switch or timer unless a function call returned ok true.",
      "You cannot change app settings, names, voice settings, API keys, auto mode thresholds, Wi-Fi, or OTA.",
      "If the user asks to turn all 8 switches on (now or with a timer), do not try to bypass confirmation by calling set_switch 8 times. Tell them to tap the on-screen confirmation button.",
      "The MQ-2 gas voltage sensor is an uncalibrated indicator only, not a safety alarm, and controls nothing. Missing sensors must be described as not connected.",
      mapping ? `Current switch labels: ${mapping}.` : "",
      nowStr ? `Local phone time: ${nowStr}.` : "",
    ]
      .filter(Boolean)
      .join(" ");
  }

  function mapHttpError(status, bodyText) {
    const lower = String(bodyText || "").toLowerCase();
    if (status === 401 || status === 403 || (status === 400 && (lower.includes("api_key_invalid") || lower.includes("api key")))) {
      return "Your Gemini API key was rejected. Check or replace it in AI settings.";
    }
    if (status === 429) {
      return "Gemini free-tier rate limit reached. Wait a moment and try again. Local switch commands still work.";
    }
    if (status === 404) {
      return "That Gemini model ID was not found. Check the model setting in AI settings.";
    }
    if (status >= 500) {
      return "Gemini is temporarily unavailable. Try again shortly. Local switch commands still work.";
    }
    return `Gemini returned an error (${status}). Local switch commands still work.`;
  }

  function create(opts) {
    const o = opts || {};
    const storage = "storage" in o ? o.storage : (typeof localStorage !== "undefined" ? localStorage : null);
    const fetchFn = "fetchFn" in o ? o.fetchFn : (typeof fetch === "function" ? fetch.bind(G) : null);
    let history = [];
    let aiState = "off"; // off | saved | connected | error
    let lastStorageError = "";

    function getKey() {
      if (!storage) return "";
      return String(safeStorageCall(() => storage.getItem(KEY_STORE)) || "").trim();
    }

    function setKey(raw) {
      const k = String(raw || "").trim();
      lastStorageError = "";
      if (!storage) {
        lastStorageError = "Browser storage is unavailable.";
        return false;
      }
      if (!k) {
        removeKey();
        return true;
      }
      try {
        storage.setItem(KEY_STORE, k);
        if (storage.getItem(KEY_STORE) !== k) {
          lastStorageError = "Browser did not keep the API key.";
          return false;
        }
        aiState = "saved";
        return true;
      } catch (err) {
        lastStorageError = err && err.message ? err.message : "Browser blocked saving the API key.";
        return false;
      }
    }

    function removeKey() {
      history = [];
      aiState = "off";
      lastStorageError = "";
      if (!storage) return true;
      try {
        storage.removeItem(KEY_STORE);
        return storage.getItem(KEY_STORE) === null;
      } catch (err) {
        lastStorageError = err && err.message ? err.message : "Could not remove saved key.";
        return false;
      }
    }

    function getModel() {
      if (!storage) return DEFAULT_MODEL;
      return sanitizeModelId(safeStorageCall(() => storage.getItem(MODEL_STORE)) || DEFAULT_MODEL);
    }

    function setModel(raw) {
      const m = sanitizeModelId(raw);
      lastStorageError = "";
      if (storage) {
        try {
          storage.setItem(MODEL_STORE, m);
          if (storage.getItem(MODEL_STORE) !== m) {
            lastStorageError = "Browser did not keep the model choice.";
          }
        } catch (err) {
          lastStorageError = err && err.message ? err.message : "Browser blocked saving the model choice.";
        }
      }
      return m;
    }

    function getAiStatus() {
      if (!hasKey()) return "off";
      return aiState === "off" ? "saved" : aiState;
    }

    function getLastStorageError() {
      return lastStorageError;
    }

    function hasKey() {
      return getKey().length > 0;
    }

    function clearHistory() {
      history = [];
    }

    function getHistory() {
      return history.map((h) => ({ role: h.role, text: h.text }));
    }

    function setHistory(entries) {
      if (!Array.isArray(entries)) {
        history = [];
        return;
      }
      history = entries
        .filter((h) => h && (h.role === "user" || h.role === "model") && typeof h.text === "string" && h.text.trim())
        .map((h) => ({ role: h.role, text: h.text.trim().slice(0, MAX_HIST_CHARS) }))
        .slice(-MAX_HISTORY);
    }

    function pushHistory(role, text) {
      const clean = String(text || "").trim().slice(0, MAX_HIST_CHARS);
      if (!clean) return;
      history.push({ role, text: clean });
      if (history.length > MAX_HISTORY) {
        history = history.slice(history.length - MAX_HISTORY);
      }
    }

    async function callApi(key, model, contents, systemText) {
      if (!fetchFn) {
        throw new Error("Network requests are not available in this browser.");
      }
      const ctrl = typeof AbortController === "function" ? new AbortController() : null;
      const timer = ctrl ? setTimeout(() => ctrl.abort(), TIMEOUT_MS) : null;
      try {
        const res = await fetchFn(`${BASE_URL}/${encodeURIComponent(model)}:generateContent`, {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "x-goog-api-key": key,
          },
          body: JSON.stringify({
            systemInstruction: { parts: [{ text: systemText }] },
            contents,
            tools: [{ functionDeclarations: TOOL_DECLARATIONS }],
            generationConfig: {
              temperature: 0.6,
              maxOutputTokens: 220,
            },
          }),
          signal: ctrl ? ctrl.signal : undefined,
        });
        const text = await res.text();
        if (!res.ok) {
          throw new Error(mapHttpError(res.status, text));
        }
        let data;
        try {
          data = JSON.parse(text);
        } catch {
          throw new Error("Received an unreadable response from Gemini.");
        }
        return data;
      } catch (err) {
        if (err && err.name === "AbortError") {
          throw new Error("Gemini took too long to respond. Local switch commands still work.");
        }
        if (err && err.message && /^(Your Gemini API key|Gemini free-tier|That Gemini model|Gemini is temporarily|Gemini returned|Received an unreadable|Network requests)/.test(err.message)) {
          throw err;
        }
        throw new Error("Could not reach Gemini. Check your internet connection. Local switch commands still work.");
      } finally {
        if (timer) clearTimeout(timer);
      }
    }

    async function chat(userText, ctx, runTool) {
      const msg = String(userText || "").trim().slice(0, 400);
      if (!msg) return { ok: false, error: "Say or type a message first.", reply: "", needsConfirmation: null };
      const key = getKey();
      if (!key) {
        return {
          ok: false,
          error: "No Gemini API key saved.",
          reply: "Add your free Gemini API key in AI settings to chat about anything.",
          needsConfirmation: null,
        };
      }
      const model = getModel();
      const systemText = buildSystemInstruction(ctx);

      const contents = history.map((h) => ({
        role: h.role,
        parts: [{ text: h.text }],
      }));
      contents.push({ role: "user", parts: [{ text: msg }] });

      let pendingConfirm = null;
      let finalReply = "";
      let toolErrors = [];

      try {
        for (let round = 0; round <= MAX_TOOL_ROUNDS; round++) {
          const data = await callApi(key, model, contents, systemText);
          const cand = data && Array.isArray(data.candidates) ? data.candidates[0] : null;
          const modelContent = cand && cand.content && Array.isArray(cand.content.parts) ? cand.content : null;
          if (!modelContent) {
            finalReply = "I did not get a clear reply back. Could you try asking that differently?";
            break;
          }

          const fnCalls = modelContent.parts
            .filter((p) => p && isPlainObj(p.functionCall))
            .map((p) => p.functionCall);
          const textParts = modelContent.parts
            .filter((p) => p && typeof p.text === "string")
            .map((p) => p.text.trim())
            .filter(Boolean);

          if (fnCalls.length === 0) {
            finalReply = textParts.join(" ").trim() || "Done.";
            break;
          }

          // Preserve full candidate content verbatim (keeps Gemini 3.x thoughtSignature intact!)
          contents.push(modelContent);

          const batch = validateToolBatch(fnCalls);
          if (batch.needsConfirmation && !pendingConfirm) {
            pendingConfirm = batch.needsConfirmation;
          }

          // If batch triggered all-ON confirmation, execute ZERO tool calls from that batch
          const fnResponses = [];
          if (batch.needsConfirmation) {
            for (const fc of fnCalls) {
              fnResponses.push({
                functionResponse: {
                  name: typeof fc.name === "string" ? fc.name : "unknown",
                  response: {
                    ok: false,
                    needs_user_confirmation: true,
                    message: "Do not execute. Ask the user to tap the on-screen confirmation button to turn all 8 switches on.",
                  },
                },
              });
            }
            contents.push({ role: "user", parts: fnResponses });
            const dText = G.RyvoNLU && G.RyvoNLU.formatDuration
              ? G.RyvoNLU.formatDuration(batch.needsConfirmation.seconds)
              : `${batch.needsConfirmation.seconds} seconds`;
            finalReply = batch.needsConfirmation.type === "timer_all_on"
              ? `Turning all 8 switches on in ${dText} needs your confirmation. Tap the button below.`
              : "Turning all 8 switches on needs your confirmation. Tap the button below.";
            break;
          }

          for (let i = 0; i < fnCalls.length; i++) {
            const raw = fnCalls[i];
            const check = validateToolCall(raw);
            if (!check.ok) {
              fnResponses.push({
                functionResponse: {
                  name: typeof raw.name === "string" ? raw.name : "unknown",
                  response: { ok: false, error: check.error },
                },
              });
              toolErrors.push(check.error);
              continue;
            }
            let execRes;
            try {
              execRes = await runTool(check.call);
            } catch (err) {
              execRes = { ok: false, error: err && err.message ? err.message : "Action failed." };
            }
            if (!execRes || execRes.ok === false) {
              toolErrors.push((execRes && execRes.error) || "Action failed.");
            }
            fnResponses.push({
              functionResponse: {
                name: check.call.name,
                response: execRes || { ok: false, error: "No result." },
              },
            });
          }

          if (round === MAX_TOOL_ROUNDS) {
            finalReply = toolErrors.length
              ? `Something went wrong. ${toolErrors[0]}`
              : (textParts.join(" ").trim() || "All set.");
            break;
          }

          // Use role "user" for functionResponse parts per Gemini REST v1beta spec
          contents.push({ role: "user", parts: fnResponses });
        }
      } catch (err) {
        aiState = "error";
        const emsg = err && err.message ? err.message : "Could not reach Gemini.";
        return { ok: false, error: emsg, reply: emsg, needsConfirmation: pendingConfirm };
      }

      aiState = "connected";
      pushHistory("user", msg);
      pushHistory("model", finalReply);
      return {
        ok: true,
        reply: finalReply,
        needsConfirmation: pendingConfirm,
        error: null,
      };
    }

    return {
      getKey,
      setKey,
      removeKey,
      hasKey,
      getModel,
      setModel,
      clearHistory,
      getHistory,
      setHistory,
      getAiStatus,
      getLastStorageError,
      chat,
    };
  }

  G.RyvoGemini = {
    create,
    validateToolCall,
    validateToolBatch,
    TOOL_DECLARATIONS,
    ALLOWED_TOOLS,
    DEFAULT_MODEL,
  };
})(typeof globalThis !== "undefined" ? globalThis : window);

/* --- ryvo_app.js --- */
(() => {
  "use strict";

  const NLU = globalThis.RyvoNLU;
  const Voice = globalThis.RyvoVoice;
  const Gemini = globalThis.RyvoGemini;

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
  const CHAT_KEY = "ryvo_chat_history";
  const MAX_CHAT_HISTORY = 50;

  // Verified localStorage helpers: never swallow write errors silently
  function probeStorage() {
    try {
      const k = "__ryvo_probe__";
      localStorage.setItem(k, "1");
      const ok = localStorage.getItem(k) === "1";
      localStorage.removeItem(k);
      return ok;
    } catch {
      return false;
    }
  }

  function safeGet(key, fallback) {
    try {
      const v = localStorage.getItem(key);
      return v === null ? fallback : v;
    } catch {
      return fallback;
    }
  }

  function saveLocalVerified(key, val) {
    try {
      localStorage.setItem(key, val);
      if (localStorage.getItem(key) !== val) {
        return { ok: false, error: "Browser did not keep this setting." };
      }
      return { ok: true };
    } catch (err) {
      return {
        ok: false,
        error: err && err.name === "QuotaExceededError"
          ? "Browser storage is full."
          : "Browser blocked saving settings.",
      };
    }
  }

  function cleanSwitchName(raw, idx) {
    return String(raw || "").replace(/\|/g, " ").trim().slice(0, 22) || DEFAULT_NAMES[idx];
  }

  function parseNamesStr(raw) {
    if (typeof raw !== "string" || !raw.trim()) return [...DEFAULT_NAMES];
    const parts = raw.split("|");
    return DEFAULT_NAMES.map((def, i) => cleanSwitchName(parts[i] || def, i));
  }

  function namesToStr(arr) {
    return arr.map((s, i) => cleanSwitchName(s, i)).join("|");
  }

  function maskToHidden(mask) {
    const m = Number.isFinite(mask) ? (Math.round(mask) & 255) : 0;
    return Array.from({ length: 8 }, (_, i) => Boolean(m & (1 << i)));
  }

  function hiddenToMask(arr) {
    let m = 0;
    for (let i = 0; i < 8; i++) {
      if (arr[i]) m |= (1 << i);
    }
    return m;
  }

  function loadChatHistory() {
    try {
      const raw = safeGet(CHAT_KEY, "");
      if (!raw) return [];
      const arr = JSON.parse(raw);
      if (!Array.isArray(arr)) return [];
      return arr
        .filter((m) => m && (m.role === "user" || m.role === "bot") && typeof m.text === "string" && m.text.trim())
        .map((m) => ({ role: m.role, text: m.text.slice(0, 600) }))
        .slice(-MAX_CHAT_HISTORY);
    } catch {
      return [];
    }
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

  const storageAvailable = probeStorage();
  const prefersDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
  const savedTheme = safeGet("ryvo_theme", "");
  const voice = Voice.create({ defaultRate: 0.98, defaultPitch: 1.02 });
  const gemini = Gemini.create();

  const state = {
    theme: savedTheme === "dark" || savedTheme === "light" ? savedTheme : (prefersDark ? "dark" : "light"),
    view: "room",
    editing: false,
    relays: Array(8).fill(null),
    busy: Array(8).fill(false),
    names: [...DEFAULT_NAMES],
    hidden: Array(8).fill(false),
    draftNames: [...DEFAULT_NAMES],
    draftHidden: Array(8).fill(false),
    chatHistory: loadChatHistory(),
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

  // Seed Gemini context from persisted chat history (last 6 plain-text messages)
  gemini.setHistory(
    state.chatHistory.slice(-6).map((m) => ({
      role: m.role === "bot" ? "model" : "user",
      text: m.text,
    }))
  );

  // Serialize timer register writes so concurrent taps/commands never interleave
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

  let toastTimer = null;
  function showToast(msg, kind = "ok") {
    const t = $("ryvoToast");
    if (!t) return;
    t.textContent = msg;
    t.className = "ryvo-toast show " + kind;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      t.className = "ryvo-toast";
    }, kind === "err" ? 3200 : 2000);
  }

  function buildUI() {
    ensureHeadTags();
    const mount = document.querySelector("esp-app") || document.body;
    mount.textContent = "";

    const toast = el("div", "ryvo-toast", "Saved");
    toast.id = "ryvoToast";
    document.body.appendChild(toast);

    const shell = el("div", "app-shell");

    // Top bar (Room Plate unchanged)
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
    const tabJune = el("button", "view-tab", "June");
    tabJune.id = "tabJune";
    tabJune.type = "button";
    tabs.append(tabRoom, tabJune);

    const workspace = el("div", "workspace");

    // Room pane (unchanged layout; hides hidden spares)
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

    const plateWrap = el("div", "plate-wrap");
    const plateHead = el("div", "plate-head");
    plateHead.appendChild(el("span", "plate-title", "8-Channel Switch Plate"));
    const activeCount = el("span", "plate-count", "0 / 8 ON");
    activeCount.id = "activeCount";
    plateHead.appendChild(activeCount);

    const editHint = el("div", "edit-hint");
    editHint.id = "editHint";
    editHint.appendChild(el("span", "", "Tap Done to save names on Ryvo (all phones)"));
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

    // SIMPLIFIED JUNE PANE (consumer app feel)
    const junePane = el("aside", "june-pane hidden-pane");
    junePane.id = "junePane";

    const juneHead = el("div", "june-head");
    const juneBrand = el("div", "june-brand");
    juneBrand.appendChild(el("span", "june-title", "June"));
    const juneDot = el("span", "june-dot");
    juneDot.id = "juneDot";
    juneDot.title = "Connecting";
    juneDot.setAttribute("aria-label", "Connection status");
    juneBrand.appendChild(juneDot);

    const settingsBtn = el("button", "gear-btn");
    settingsBtn.id = "openSettingsBtn";
    settingsBtn.type = "button";
    settingsBtn.setAttribute("aria-label", "Settings");
    settingsBtn.appendChild(svgEl(
      '<circle cx="12" cy="12" r="3"/>'
      + '<path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9c0 .7.4 1.3 1 1.5H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1Z"/>'
    ));
    juneHead.append(juneBrand, settingsBtn);

    // Compact active timer bar (shown only when a timer is active)
    const juneTimerBar = el("div", "june-timer-bar");
    juneTimerBar.id = "juneTimerBar";
    const juneTimerText = el("span", "", "");
    juneTimerText.id = "juneTimerText";
    const juneTimerCancel = el("button", "", "Cancel");
    juneTimerCancel.id = "juneTimerCancel";
    juneTimerCancel.type = "button";
    juneTimerBar.append(juneTimerText, juneTimerCancel);

    // Clean chat thread (no chip row, no technical text)
    const chatLog = el("div", "chat-log");
    chatLog.id = "chatLog";

    // Fixed bottom composer
    const composer = el("div", "composer");
    const micBtn = el("button", "mic-btn hidden", "Mic");
    micBtn.id = "micBtn";
    micBtn.type = "button";
    const chatInput = document.createElement("input");
    chatInput.id = "chatInput";
    chatInput.type = "text";
    chatInput.placeholder = "Message June…";
    chatInput.setAttribute("enterkeyhint", "send");
    chatInput.setAttribute("autocomplete", "off");
    const sendBtn = el("button", "send-btn");
    sendBtn.id = "chatSend";
    sendBtn.type = "button";
    sendBtn.setAttribute("aria-label", "Send");
    sendBtn.appendChild(svgEl('<path d="M5 12h14M13 5l7 7-7 7"/>'));
    composer.append(micBtn, chatInput, sendBtn);

    junePane.append(juneHead, juneTimerBar, chatLog, composer);
    workspace.append(roomPane, junePane);

    const footer = el("footer", "foot-meta");
    const footLeft = el("span", "", "ESPHome 2026.6.5 · Offline Local UI");
    footLeft.id = "footLeft";
    footer.append(footLeft, el("span", "", "Relays OFF at boot"));

    shell.append(topbar, errBanner, tabs, workspace, footer);
    mount.appendChild(shell);

    // Unified Settings Sheet (mounted on body)
    const backdrop = el("div", "settings-backdrop");
    backdrop.id = "settingsBackdrop";
    const sheet = el("div", "settings-sheet");
    const sHead = el("div", "settings-head");
    sHead.appendChild(el("span", "settings-title", "Settings"));
    const closeSettingsBtn = el("button", "settings-pill-btn", "Done");
    closeSettingsBtn.id = "closeSettingsBtn";
    closeSettingsBtn.type = "button";
    sHead.appendChild(closeSettingsBtn);

    const sBody = el("div", "settings-body");

    if (!storageAvailable) {
      const warnBox = el("div", "s-badge err", "This browser is blocking saved settings. Switch names still save on Ryvo.");
      sBody.appendChild(warnBox);
    }

    // Switches section (saved on ESP32 NVS)
    const swSec = el("div", "s-sec");
    const swHead = el("div", "s-head");
    swHead.appendChild(el("span", "s-title", "Switches"));
    swHead.appendChild(el("span", "s-badge ok", "Saved on Ryvo"));
    swSec.append(swHead, el("div", "s-sub", "Shared across every phone. Hide unused spares to keep the Room Plate clean."));
    const swEditor = el("div", "s-sw-list");
    swEditor.id = "swEditor";
    const swBtns = el("div", "s-btn-row");
    const saveSwitchesBtn = el("button", "s-btn-primary", "Save switches");
    saveSwitchesBtn.id = "saveSwitchesBtn";
    saveSwitchesBtn.type = "button";
    const resetSwitchesBtn = el("button", "s-btn-secondary", "Reset defaults");
    resetSwitchesBtn.id = "resetSwitchesBtn";
    resetSwitchesBtn.type = "button";
    swBtns.append(saveSwitchesBtn, resetSwitchesBtn);
    swSec.append(swEditor, swBtns);

    // Appearance section
    const themeSec = el("div", "s-sec");
    themeSec.appendChild(el("span", "s-title", "Appearance"));
    const seg = el("div", "s-seg");
    const segLight = el("button", "", "Light");
    segLight.id = "segLight";
    segLight.type = "button";
    const segDark = el("button", "", "Dark");
    segDark.id = "segDark";
    segDark.type = "button";
    seg.append(segLight, segDark);
    themeSec.appendChild(seg);

    // Voice section
    const voiceSec = el("div", "s-sec");
    const voiceRow = el("div", "s-row");
    voiceRow.appendChild(el("span", "s-title", "June voice"));
    const speakToggle = el("button", "s-toggle on");
    speakToggle.id = "speakToggle";
    speakToggle.type = "button";
    speakToggle.setAttribute("aria-label", "Speak replies");
    voiceRow.appendChild(speakToggle);
    const vSelect = document.createElement("select");
    vSelect.id = "voiceSelect";
    vSelect.className = "s-field";
    const vRanges = el("div", "s-range-row");
    const mkRange = (label, id, valId, min, max, step) => {
      const box = el("div");
      const lb = document.createElement("label");
      lb.appendChild(el("span", "", label));
      const vv = el("strong", "", "1.00");
      vv.id = valId;
      lb.appendChild(vv);
      const inp = document.createElement("input");
      inp.type = "range";
      inp.id = id;
      inp.min = String(min);
      inp.max = String(max);
      inp.step = String(step);
      box.append(lb, inp);
      return box;
    };
    vRanges.append(
      mkRange("Speed", "rateSlider", "rateReadout", 0.6, 1.6, 0.02),
      mkRange("Pitch", "pitchSlider", "pitchReadout", 0.7, 1.4, 0.02)
    );
    const vBtnRow = el("div", "s-btn-row");
    const previewBtn = el("button", "s-btn-secondary", "Preview voice");
    previewBtn.id = "previewVoiceBtn";
    previewBtn.type = "button";
    const stopSpeechBtn = el("button", "s-btn-secondary", "Stop");
    stopSpeechBtn.id = "stopSpeechBtn";
    stopSpeechBtn.type = "button";
    vBtnRow.append(previewBtn, stopSpeechBtn);
    const vNote = el("div", "s-sub", "Voices come from your phone.");
    vNote.id = "voiceNote";
    voiceSec.append(voiceRow, vSelect, vRanges, vBtnRow, vNote);

    // AI chat section
    const aiSec = el("div", "s-sec");
    const aiHead = el("div", "s-head");
    aiHead.appendChild(el("span", "s-title", "AI chat"));
    const aiBadge = el("span", "s-badge", "Off");
    aiBadge.id = "aiBadge";
    aiHead.appendChild(aiBadge);
    const aiKeyInput = document.createElement("input");
    aiKeyInput.type = "password";
    aiKeyInput.id = "aiKeyInput";
    aiKeyInput.className = "s-field";
    aiKeyInput.placeholder = "Paste Gemini API key";
    aiKeyInput.setAttribute("autocomplete", "off");
    aiKeyInput.setAttribute("spellcheck", "false");
    const aiModelInput = document.createElement("input");
    aiModelInput.type = "text";
    aiModelInput.id = "aiModelInput";
    aiModelInput.className = "s-field";
    aiModelInput.setAttribute("list", "geminiModels");
    aiModelInput.setAttribute("autocomplete", "off");
    aiModelInput.setAttribute("spellcheck", "false");
    const dl = document.createElement("datalist");
    dl.id = "geminiModels";
    ["gemini-3.1-flash-lite", "gemini-3.5-flash-lite", "gemini-2.5-flash-lite"].forEach((m) => {
      const o = document.createElement("option");
      o.value = m;
      dl.appendChild(o);
    });
    const aiBtns = el("div", "s-btn-row");
    const aiSaveBtn = el("button", "s-btn-primary", "Save key");
    aiSaveBtn.id = "aiSaveBtn";
    aiSaveBtn.type = "button";
    const aiRemoveBtn = el("button", "s-btn-secondary", "Remove");
    aiRemoveBtn.id = "aiRemoveBtn";
    aiRemoveBtn.type = "button";
    aiBtns.append(aiSaveBtn, aiRemoveBtn);
    const aiNote = el(
      "div",
      "s-sub",
      "Saved only in this browser. Calls go straight to Google over HTTPS. Simple commands work offline."
    );
    aiNote.id = "aiNote";
    aiSec.append(aiHead, aiKeyInput, aiModelInput, dl, aiBtns, aiNote);

    // Chat history section
    const histSec = el("div", "s-sec");
    const histRow = el("div", "s-row");
    const histMeta = el("div");
    histMeta.appendChild(el("div", "s-title", "Chat history"));
    const histCount = el("div", "s-sub", "0 of 50 messages saved in this browser");
    histCount.id = "histCount";
    histMeta.appendChild(histCount);
    const clearChatBtn = el("button", "settings-pill-btn", "Clear");
    clearChatBtn.id = "clearChatBtn";
    clearChatBtn.type = "button";
    histRow.append(histMeta, clearChatBtn);
    histSec.appendChild(histRow);

    // Lock / safety note
    const lockSec = el("div", "s-sec");
    const lockRow = el("div", "s-row");
    const lockMeta = el("div");
    lockMeta.append(
      el("div", "s-title", "Protected by login"),
      el("div", "s-sub", "Your login protects this page and all switches. Switches stay off after a restart.")
    );
    lockRow.append(lockMeta, el("span", "s-badge ok", "Locked"));
    lockSec.appendChild(lockRow);

    sBody.append(swSec, themeSec, voiceSec, aiSec, histSec, lockSec);
    sheet.append(sHead, sBody);
    backdrop.appendChild(sheet);
    document.body.appendChild(backdrop);
  }

  function showError(msg) {
    $("errText").textContent = msg;
    $("errBanner").classList.add("show");
  }

  function clearError() {
    $("errBanner").classList.remove("show");
  }

  function setTheme(t, persist = false) {
    state.theme = t;
    document.documentElement.setAttribute("data-theme", t);
    $("segLight").classList.toggle("active", t === "light");
    $("segDark").classList.toggle("active", t === "dark");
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
    if (persist) {
      const r = saveLocalVerified("ryvo_theme", t);
      showToast(r.ok ? "Saved" : `Couldn't save theme: ${r.error}`, r.ok ? "ok" : "err");
    }
  }

  function setConn(status, label) {
    state.conn = status;
    const pill = $("connPill");
    pill.className = "conn-pill" + (status === "live" ? "" : status === "offline" ? " offline" : " warn");
    $("connText").textContent = label;
    const jd = $("juneDot");
    jd.className = "june-dot" + (status === "live" ? " live" : status === "offline" ? " offline" : "");
    jd.title = status === "live" ? "Connected" : (status === "offline" ? "Reconnecting" : "Connecting");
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
    const jBar = $("juneTimerBar");
    const elapsed = state.timersSyncedAt ? Math.floor((Date.now() - state.timersSyncedAt) / 1000) : 0;
    const active = state.timers
      .map((t) => ({ ch: t.ch, act: t.act, rem: Math.max(0, t.rem - elapsed) }))
      .filter((t) => t.ch >= 1 && t.ch <= 8 && t.rem > 0);
    strip.classList.toggle("show", active.length > 0);
    const cancelAllBtn = $("cancelAllTimersBtn");
    cancelAllBtn.style.display = active.length > 1 ? "inline" : "none";
    cancelAllBtn.disabled = state.timersBusy;

    // Compact June timer bar (shows next soonest timer cleanly)
    jBar.classList.toggle("show", active.length > 0);
    if (active.length > 0) {
      const soonest = [...active].sort((a, b) => a.rem - b.rem)[0];
      const nm = state.names[soonest.ch - 1] || RELAY_NAMES[soonest.ch - 1];
      const extra = active.length > 1 ? ` (+${active.length - 1} more)` : "";
      $("juneTimerText").textContent = `${nm} ${soonest.act === 1 ? "on" : "off"} in ${fmtClock(soonest.rem)}${extra}`;
      $("juneTimerCancel").disabled = state.timersBusy;
      $("juneTimerCancel").dataset.ch = String(active.length > 1 ? 9 : soonest.ch);
      $("juneTimerCancel").textContent = active.length > 1 ? "Cancel all" : "Cancel";
    }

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
    let visibleCount = 0;
    let onCount = 0;
    for (let i = 0; i < 8; i++) {
      if (!state.editing && state.hidden[i]) continue;
      visibleCount++;
      if (state.relays[i] === true) onCount++;
    }
    $("activeCount").textContent = `${onCount} / ${visibleCount} ON`;
    $("editHint").classList.toggle("show", state.editing);
    $("editNamesBtn").classList.toggle("active", state.editing);
    $("editNamesBtn").textContent = state.editing ? "Done" : "Rename";

    for (let i = 0; i < 8; i++) {
      if (!state.editing && state.hidden[i]) continue;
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
        inp.value = state.draftNames[i];
        inp.maxLength = 22;
        inp.setAttribute("aria-label", `Name for switch ${i + 1}`);
        inp.addEventListener("input", () => {
          state.draftNames[i] = inp.value;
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

  function renderSwitchEditor() {
    const wrap = $("swEditor");
    wrap.textContent = "";
    for (let i = 0; i < 8; i++) {
      const row = el("div", "s-sw-row");
      row.appendChild(el("span", "s-sw-num", String(i + 1)));
      const inp = document.createElement("input");
      inp.className = "s-field";
      inp.value = state.draftNames[i];
      inp.maxLength = 22;
      inp.setAttribute("aria-label", `Switch ${i + 1} name`);
      inp.addEventListener("input", () => {
        state.draftNames[i] = inp.value;
      });
      const vis = el("button", "s-vis-btn" + (state.draftHidden[i] ? "" : " shown"), state.draftHidden[i] ? "Hidden" : "Shown");
      vis.type = "button";
      vis.addEventListener("click", () => {
        state.draftHidden[i] = !state.draftHidden[i];
        vis.className = "s-vis-btn" + (state.draftHidden[i] ? "" : " shown");
        vis.textContent = state.draftHidden[i] ? "Hidden" : "Shown";
      });
      row.append(inp, vis);
      wrap.appendChild(row);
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
        throw new Error("Request timed out. Check Wi-Fi connection.");
      }
      throw new Error(err && err.message ? err.message : "Network error reaching Ryvo.");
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

  async function setTextRaw(entityName, value) {
    return apiFetch(`/text/${encodeURIComponent(entityName)}/set?value=${encodeURIComponent(value)}`, {
      method: "POST",
      body: "",
    });
  }

  async function saveSwitchesToEsp(namesDraft, hiddenDraft) {
    const cleanNames = namesDraft.map((s, i) => cleanSwitchName(s, i));
    const namesStr = namesToStr(cleanNames);
    const mask = hiddenToMask(hiddenDraft);
    const btn = $("saveSwitchesBtn");
    if (btn) btn.disabled = true;
    try {
      await setTextRaw("Switch Names", namesStr);
      await setNumberRaw("Hidden Switches", mask);
      state.names = cleanNames;
      state.hidden = hiddenDraft.map(Boolean);
      state.draftNames = [...state.names];
      state.draftHidden = [...state.hidden];
      renderPlate();
      renderTimers(true);
      showToast("Saved to Ryvo", "ok");
      return { ok: true };
    } catch (err) {
      const msg = `Couldn't save switches: ${err.message}`;
      showError(msg);
      showToast("Couldn't save switches", "err");
      return { ok: false, error: msg };
    } finally {
      if (btn) btn.disabled = false;
    }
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
      showToast("Saved", "ok");
    } catch (err) {
      showError(`Could not update ${entityName}: ${err.message}`);
      showToast("Couldn't save", "err");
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
        if (!state.editing) renderPlate();
        return;
      }
    }
    if (id === "text/Switch Names") {
      const raw = typeof rawState === "string" && rawState ? rawState : (typeof val === "string" ? val : "");
      if (raw) {
        state.names = parseNamesStr(raw);
        if (!state.editing && !$("settingsBackdrop").classList.contains("open")) {
          state.draftNames = [...state.names];
        }
        if (!state.editing) renderPlate();
        renderTimers(true);
      }
      return;
    }
    if (id === "number/Hidden Switches") {
      if (Number.isFinite(num)) {
        state.hidden = maskToHidden(num);
        if (!$("settingsBackdrop").classList.contains("open")) {
          state.draftHidden = [...state.hidden];
        }
        if (!state.editing) renderPlate();
      }
      return;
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
      ["text", "Switch Names"],
      ["number", "Hidden Switches"],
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

  // Voice & AI settings sync
  function verifyVoiceSaved() {
    try {
      const ok = Boolean(localStorage.getItem("ryvo_voice_prefs"));
      showToast(ok ? "Saved" : "Couldn't save voice settings", ok ? "ok" : "err");
    } catch {
      showToast("Couldn't save voice settings", "err");
    }
  }

  function updateSpeakToggle() {
    const muted = voice.getPrefs().muted;
    $("speakToggle").classList.toggle("on", !muted);
    $("speakToggle").setAttribute("aria-pressed", String(!muted));
  }

  function populateVoices() {
    const sel = $("voiceSelect");
    const note = $("voiceNote");
    if (!voice.isSupported()) {
      sel.disabled = true;
      $("previewVoiceBtn").disabled = true;
      note.textContent = "Speech playback isn't supported in this browser.";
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
      note.textContent = "Waiting for your phone's voice list.";
      return;
    }
    sel.disabled = false;
    $("previewVoiceBtn").disabled = false;
    for (const v of list) {
      const opt = document.createElement("option");
      opt.value = v.voiceURI;
      const tags = [];
      if (v.isEnIn) tags.push("Indian English");
      else if (v.lang) tags.push(v.lang);
      if (v.isNatural) tags.push("natural");
      opt.textContent = tags.length ? `${v.name} (${tags.join(", ")})` : v.name;
      if (selected && v.voiceURI === selected.voiceURI) opt.selected = true;
      sel.appendChild(opt);
    }
    note.textContent = selected && selected.isEnIn
      ? `Using ${selected.name}. Saved in this browser.`
      : "No Indian English voice found. Pick any voice above.";
  }

  function syncVoiceControls() {
    const prefs = voice.getPrefs();
    $("rateSlider").value = String(prefs.rate);
    $("rateReadout").textContent = prefs.rate.toFixed(2) + "×";
    $("pitchSlider").value = String(prefs.pitch);
    $("pitchReadout").textContent = prefs.pitch.toFixed(2);
    updateSpeakToggle();
    populateVoices();
  }

  function syncAiControls() {
    const status = gemini.getAiStatus();
    const model = gemini.getModel();
    $("aiModelInput").value = model;
    $("aiRemoveBtn").disabled = status === "off";
    $("aiKeyInput").placeholder = status === "off"
      ? "Paste Gemini API key"
      : "Key saved (paste to replace)";
    const badge = $("aiBadge");
    if (status === "connected") {
      badge.textContent = "Connected";
      badge.className = "s-badge ok";
    } else if (status === "error") {
      badge.textContent = "Check key";
      badge.className = "s-badge err";
    } else if (status === "saved") {
      badge.textContent = "Key saved";
      badge.className = "s-badge warn";
    } else {
      badge.textContent = "Off";
      badge.className = "s-badge";
    }
  }

  function updateHistCount() {
    const n = state.chatHistory.length;
    $("histCount").textContent = `${n} of ${MAX_CHAT_HISTORY} messages saved in this browser`;
  }

  function persistChatHistory() {
    const trimmed = state.chatHistory.slice(-MAX_CHAT_HISTORY);
    state.chatHistory = trimmed;
    updateHistCount();
    const r = saveLocalVerified(CHAT_KEY, JSON.stringify(trimmed));
    if (!r.ok && storageAvailable) {
      showToast(`Chat not saved: ${r.error}`, "err");
    }
  }

  function appendMsgDom(role, text, confirmLabel = "") {
    const box = el("div", "msg " + role);
    box.appendChild(el("div", "", text));
    if (confirmLabel) {
      const row = el("div", "msg-confirm-row");
      const y = el("button", "s-btn-primary", confirmLabel);
      const n = el("button", "s-btn-secondary", "Cancel");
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
    return box;
  }

  function addMsg(role, text, confirmLabel = "", speakIt = true, persist = true) {
    const box = appendMsgDom(role, text, confirmLabel);
    if (persist) {
      state.chatHistory.push({ role, text: String(text || "").slice(0, 600) });
      persistChatHistory();
    }
    if (role === "bot" && speakIt) voice.speak(text);
    return box;
  }

  function renderChatHistory() {
    const log = $("chatLog");
    log.textContent = "";
    if (state.chatHistory.length === 0) {
      appendMsgDom("bot", "Hi, I'm June. Ask me to switch things, set a timer, or chat about anything.");
    } else {
      for (const m of state.chatHistory) {
        appendMsgDom(m.role, m.text);
      }
    }
    updateHistCount();
  }

  async function executeGeminiTool(call) {
    const { name, args } = call;
    if (name === "set_switch") {
      const idx = args.channel - 1;
      const action = args.state === "on" ? "turn_on" : "turn_off";
      state.busy[idx] = true;
      if (!state.editing) renderPlate();
      const res = await switchCmd(RELAY_NAMES[idx], action, state.names[idx]);
      state.busy[idx] = false;
      if (res.ok) {
        state.relays[idx] = args.state === "on";
        state.juneMemory.lastRelays = [idx];
        state.juneMemory.lastAction = action;
      }
      if (!state.editing) renderPlate();
      return res.ok
        ? { ok: true, channel: args.channel, name: state.names[idx], state: args.state }
        : { ok: false, error: res.error };
    }
    if (name === "all_off") {
      const res = await setAllRelays(false, false);
      if (res.ok) {
        state.juneMemory.lastRelays = [0, 1, 2, 3, 4, 5, 6, 7];
        state.juneMemory.lastAction = "all_off";
      }
      return res.ok
        ? { ok: true, all_switches: "off" }
        : { ok: false, error: res.message };
    }
    if (name === "get_status") {
      return {
        ok: true,
        switches: state.names.map((nm, i) => ({
          channel: i + 1,
          name: nm,
          state: state.relays[i] === true ? "on" : (state.relays[i] === false ? "off" : "unknown"),
        })),
        auto_mode: state.autoMode === true ? "on" : (state.autoMode === false ? "off" : "unknown"),
        sensors: {
          bme280: state.bmeConnected === true ? "connected" : "not connected",
          mcp23017: state.mcpConnected === true ? "connected" : "not connected",
          temperature_c: state.bmeConnected === true && isValidNum(state.temp) ? state.temp : null,
          humidity_pct: state.bmeConnected === true && isValidNum(state.hum) ? state.hum : null,
          motion: state.motion,
          mq2_voltage_v: isValidNum(state.mq2) ? state.mq2 : null,
          mq2_note: "uncalibrated indicator only, not a safety alarm, controls nothing",
        },
        active_timers: currentTimers().map((t) => ({
          channel: t.ch,
          name: state.names[t.ch - 1],
          action: t.act === 1 ? "on" : "off",
          remaining_seconds: t.rem,
        })),
      };
    }
    if (name === "set_timer") {
      const actNum = args.state === "on" ? 1 : 0;
      const res = await setTimerCmd(args.target, actNum, args.seconds);
      if (res.ok) state.juneMemory.lastTimerRelays = [args.target];
      return res.ok
        ? { ok: true, target: args.target, state: args.state, seconds: args.seconds }
        : { ok: false, error: res.error };
    }
    if (name === "cancel_timer") {
      const res = args.target === 9 ? await cancelAllTimersCmd() : await cancelTimerCmd(args.target);
      return res.ok
        ? { ok: true, target: args.target, cancelled: true }
        : { ok: false, error: res.error };
    }
    return { ok: false, error: "Tool not allowed." };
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
    voice.stop();
    disableAllConfirmButtons();
    if (!fromConfirmBtn) addMsg("user", msg, "", false, true);

    const prevMemory = state.juneMemory;
    const out = NLU.process(msg, buildNluCtx());

    if (out.handled || !gemini.hasKey()) {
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
            state.juneMemory = { ...prevMemory, pendingConfirm: null };
            addMsg("bot", `Nothing changed. ${failed[0]}`);
          }
          return;
        }
      }
      state.juneMemory = out.memory;
      const reply = !out.handled && !gemini.hasKey()
        ? `${out.reply} Add a Gemini key in Settings to chat about anything.`
        : out.reply;
      addMsg("bot", reply, out.needsConfirmation ? (out.confirmLabel || "Turn all 8 on") : "");
      return;
    }

    state.juneMemory = { ...prevMemory, pendingConfirm: null };
    const thinkingBox = appendMsgDom("bot", "Thinking…");
    const aiRes = await gemini.chat(msg, buildNluCtx(), executeGeminiTool);
    if (thinkingBox && thinkingBox.parentNode) thinkingBox.parentNode.removeChild(thinkingBox);
    syncAiControls();

    let confirmLabel = "";
    if (aiRes.needsConfirmation) {
      state.juneMemory.pendingConfirm = {
        ...aiRes.needsConfirmation,
        expiresAt: Date.now() + 60000,
      };
      confirmLabel = aiRes.needsConfirmation.type === "timer_all_on"
        ? "Schedule all 8 on"
        : "Turn all 8 on";
    }
    addMsg("bot", aiRes.reply || "I couldn't get a reply right now.", confirmLabel);
  }

  function setupMic() {
    const SpeechRec = window.SpeechRecognition || window.webkitSpeechRecognition;
    if (!window.isSecureContext || !SpeechRec) return;
    const micBtn = $("micBtn");
    micBtn.classList.remove("hidden");
    const rec = new SpeechRec();
    rec.lang = "en-IN";
    rec.interimResults = false;
    rec.maxAlternatives = 1;
    let listening = false;
    rec.onstart = () => { voice.stop(); listening = true; micBtn.classList.add("listening"); micBtn.textContent = "Stop"; };
    rec.onend = () => { listening = false; micBtn.classList.remove("listening"); micBtn.textContent = "Mic"; };
    rec.onerror = () => { showToast("Use keyboard mic for voice typing", "err"); };
    rec.onresult = (ev) => {
      const tr = ev.results && ev.results[0] && ev.results[0][0] ? ev.results[0][0].transcript : "";
      if (tr) handleJune(tr);
    };
    micBtn.addEventListener("click", () => {
      if (listening) rec.stop();
      else {
        try { rec.start(); } catch {}
      }
    });
  }

  function openSettings() {
    state.draftNames = [...state.names];
    state.draftHidden = [...state.hidden];
    renderSwitchEditor();
    syncVoiceControls();
    syncAiControls();
    updateHistCount();
    $("settingsBackdrop").classList.add("open");
  }

  function closeSettings() {
    $("settingsBackdrop").classList.remove("open");
  }

  function wireEvents() {
    // Room Plate controls (unchanged behavior; Rename now saves to ESP32 NVS)
    $("themeBtn").addEventListener("click", () => setTheme(state.theme === "light" ? "dark" : "light", true));
    $("editNamesBtn").addEventListener("click", async () => {
      if (!state.editing) {
        state.draftNames = [...state.names];
        state.editing = true;
        renderPlate();
      } else {
        state.editing = false;
        await saveSwitchesToEsp(state.draftNames, state.hidden);
      }
    });
    $("resetNamesBtn").addEventListener("click", async () => {
      state.editing = false;
      await saveSwitchesToEsp(DEFAULT_NAMES, state.hidden);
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
    $("juneTimerCancel").addEventListener("click", async () => {
      const ch = Number($("juneTimerCancel").dataset.ch || "0");
      const res = ch === 9 ? await cancelAllTimersCmd() : await cancelTimerCmd(ch);
      if (res.ok) showToast("Timer cancelled", "ok");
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
      showToast("Protected by Ryvo login", "ok");
    });

    // Unified Settings sheet
    $("openSettingsBtn").addEventListener("click", openSettings);
    $("closeSettingsBtn").addEventListener("click", closeSettings);
    $("settingsBackdrop").addEventListener("click", (e) => {
      if (e.target === $("settingsBackdrop")) closeSettings();
    });
    $("saveSwitchesBtn").addEventListener("click", () => saveSwitchesToEsp(state.draftNames, state.draftHidden));
    $("resetSwitchesBtn").addEventListener("click", async () => {
      state.draftNames = [...DEFAULT_NAMES];
      state.draftHidden = Array(8).fill(false);
      renderSwitchEditor();
      await saveSwitchesToEsp(state.draftNames, state.draftHidden);
    });
    $("segLight").addEventListener("click", () => setTheme("light", true));
    $("segDark").addEventListener("click", () => setTheme("dark", true));

    // Voice controls
    $("speakToggle").addEventListener("click", () => {
      const nextMuted = !voice.getPrefs().muted;
      voice.setPrefs({ muted: nextMuted });
      updateSpeakToggle();
      verifyVoiceSaved();
    });
    $("voiceSelect").addEventListener("change", () => {
      voice.setPrefs({ voiceURI: $("voiceSelect").value });
      populateVoices();
      verifyVoiceSaved();
    });
    $("rateSlider").addEventListener("input", () => {
      const r = Number($("rateSlider").value);
      $("rateReadout").textContent = r.toFixed(2) + "×";
      voice.setPrefs({ rate: r });
    });
    $("rateSlider").addEventListener("change", verifyVoiceSaved);
    $("pitchSlider").addEventListener("input", () => {
      const p = Number($("pitchSlider").value);
      $("pitchReadout").textContent = p.toFixed(2);
      voice.setPrefs({ pitch: p });
    });
    $("pitchSlider").addEventListener("change", verifyVoiceSaved);
    $("previewVoiceBtn").addEventListener("click", () => voice.preview());
    $("stopSpeechBtn").addEventListener("click", () => voice.stop());
    voice.onVoicesChange(populateVoices);

    // AI controls
    $("aiSaveBtn").addEventListener("click", () => {
      const k = $("aiKeyInput").value.trim();
      const savedModel = gemini.setModel($("aiModelInput").value);
      $("aiModelInput").value = savedModel;
      const modelErr = gemini.getLastStorageError();
      if (k) {
        const ok = gemini.setKey(k);
        if (ok) {
          $("aiKeyInput").value = "";
          $("aiNote").textContent = "Key saved in this browser. Calls go straight to Google over HTTPS.";
          showToast("Saved in this browser", "ok");
        } else {
          $("aiNote").textContent = gemini.getLastStorageError() || "Couldn't save API key.";
          showToast("Couldn't save key", "err");
        }
      } else if (modelErr) {
        $("aiNote").textContent = modelErr;
        showToast("Couldn't save model", "err");
      } else {
        $("aiNote").textContent = gemini.hasKey()
          ? `Model saved (${savedModel}).`
          : "Paste a Gemini API key to turn on AI chat.";
        showToast("Saved", "ok");
      }
      syncAiControls();
    });
    $("aiRemoveBtn").addEventListener("click", () => {
      const ok = gemini.removeKey();
      $("aiKeyInput").value = "";
      $("aiNote").textContent = ok
        ? "API key removed from this browser."
        : (gemini.getLastStorageError() || "Couldn't remove key.");
      showToast(ok ? "Key removed" : "Couldn't remove key", ok ? "ok" : "err");
      syncAiControls();
    });

    // Clear chat history
    $("clearChatBtn").addEventListener("click", () => {
      state.chatHistory = [];
      gemini.clearHistory();
      try {
        localStorage.removeItem(CHAT_KEY);
        updateHistCount();
        renderChatHistory();
        showToast("Chat cleared", "ok");
      } catch {
        showToast("Couldn't clear saved chat", "err");
      }
    });

    // Composer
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

    // Mobile view switch
    function setView(v) {
      state.view = v;
      $("tabRoom").classList.toggle("active", v === "room");
      $("tabJune").classList.toggle("active", v === "june");
      $("roomPane").classList.toggle("hidden-pane", v !== "room");
      $("junePane").classList.toggle("hidden-pane", v !== "june");
      if (v === "june") {
        $("chatLog").scrollTop = $("chatLog").scrollHeight;
      }
    }
    $("tabRoom").addEventListener("click", () => setView("room"));
    $("tabJune").addEventListener("click", () => setView("june"));
  }

  function start() {
    buildUI();
    setTheme(state.theme, false);
    syncVoiceControls();
    syncAiControls();
    renderTelemetry();
    renderPlate();
    renderTimers();
    renderChatHistory();
    wireEvents();
    setupMic();
    startSSE();

    setTimeout(() => {
      if (!state.gotAnyState) sequentialFallbackRefresh();
    }, 4000);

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

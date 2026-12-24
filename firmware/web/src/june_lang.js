((G)=>{
"use strict";
const BN_R=/[\u0980-\u09FF]/,HI_R=/[\u0900-\u097F]/;
const BND="০১২৩৪৫৬৭৮৯",HID="०१२३४५६७८९";
const DEF=["Light","Fan","Spare 3","Spare 4","Spare 5","Spare 6","Spare 7","Spare 8"];
const convDig=s=>s.replace(/[০-৯]/g,c=>String(BND.indexOf(c))).replace(/[०-९]/g,c=>String(HID.indexOf(c)));
const A=Array.isArray;
const U0="(?<![\\p{L}\\p{N}\\p{M}])",U1="(?![\\p{L}\\p{N}\\p{M}])";
const HI_LAT=new Set("kar karo kardo kariye kijiye chalu chaloo jalao jala jalado bujha bujhao bujhado band bandh bund mat nahi nahin batti pankha pankhaa sab sabkuch kaun kaunsa kitna kitne kahan kaha kab kyun kyo kaise yaad bhool radd mita routine banao bana banaiye subah raat shaam dopahar baje ghanta ghante minat minute minit sekand aadha adha dedh roj rozz pratidin somwar sombar mangalwar budhwar guruwar shukrawar shaniwar ravivar".split(" "));
const BN_LAT=new Set("koro kor korun chalu chaloo jalao jala nivo nivao nivhe neba nebhe bondho bondh mat bati baati batti pakha pakhha pakhi shob sob sobkichu koto kothay keno kemon mone bhule radd muchhe mucho muchai routine banao banaiye banan toiri sokal sokale raat sondha sondhe bikele dupure baje ghonta ghanti minit minut sekend aadha adha dedh roj protidin sombar mongolbar budhbar brihospotibar shukrobar shonibar robibar".split(" "));

function detect(text){
const t=String(text||"");
const bnN=(t.match(/[\u0980-\u09FF]/g)||[]).length,hiN=(t.match(/[\u0900-\u097F]/g)||[]).length;
if(bnN||hiN)return{lang:bnN>=hiN?"bn":"hi",script:"native"};
const toks=t.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean);
let hi=0,bn=0;
for(const w of toks){if(HI_LAT.has(w))hi++;if(BN_LAT.has(w))bn++}
if(hi||bn)return{lang:bn>hi?"bn":hi>bn?"hi":"hi",script:"latin"};
return{lang:"en",script:"latin"};
}

const RP=(p,rep)=>[new RegExp(p,"gi"),rep];
const PH=[
// "চালু না বন্ধ" / "चालू ना बंद" questions use না/ना as "or", not negation.
// Rewrite them to a real "or" before the token dictionary maps নा -> don't.
RP(`${U0}((?:চালু|অন|অফ|বন্ধ|জ্বালা|নিভ|নেভ|বুঝ)(?:\\s*আছে)?)\\s*(?:না|na)\\s*((?:চালু|অন|অফ|বন্ধ|জ্বালা|নিভ|নেভ|বুঝ)(?:\\s*আছে)?)${U1}`,"$1 or $2"),
RP(`${U0}((?:चालू|ऑन|ऑफ़|ऑफ|बंद|जला|बुझ)(?:\\s*है)?)\\s*(?:ना|na)\\s*((?:चालू|ऑन|ऑफ़|ऑफ|बंद|जला|बुझ)(?:\\s*है)?)${U1}`,"$1 or $2"),
RP(`${U0}((?:on|off|chalu|chaloo|band|bandh|bund|bondho|bondh|nivo|nivao|jalao|jala)(?:\\s*(?:ache|hai))?)\\s*(?:na|nahi)\\s*((?:on|off|chalu|chaloo|band|bandh|bund|bondho|bondh|nivo|nivao|jalao|jala)(?:\\s*(?:ache|hai))?)${U1}`,"$1 or $2"),
RP(`${U0}(?:कितने?|kitne|kitna)\\s*(?:बजे|baje)${U1}`,"what time"),
RP(`${U0}(?:কটা|কয়টা|koto|koyta)\\s*(?:বাজে|baje)${U1}`,"what time"),
RP(`${U0}याद\\s*रख(?:ो|ना|िए|ूँ)${U1}|yaad rakh(?:na|o)?${U1}`,"remember"),
RP(`${U0}भूल\\s*जा(?:ओ|ना)?${U1}|bhool ja(?:o|na)?${U1}`,"forget"),
RP(`${U0}\u09AE\u09A8\u09C7\\s*\u09B0(?:\u0996\u09CB|\u09BE\u0996\u09CB|\u09BE\u0996\u09A8|\u09C7\u0996\u09CB)${U1}|mon\\s*e?\\s*rakho${U1}`,"remember"),
RP(`${U0}মনে\\s*আছে${U1}|mon\\s*ache${U1}`,"do you remember"),
RP(`${U0}ভুলে\\s*(?:যাও|জাও)${U1}|bhule\\s*ja(?:o)?${U1}`,"forget"),
RP(`${U0}(?:रूटीन|रूटिन|রুটিন|routine|rutine)\\s*(?:चलाओ|चलाना|চালাও|চালান|chalao)${U1}`,"run routine"),
RP(`(?:रूटीन|रूटिन|রুটিন|routine)\\s*(?:बनाओ|बना\\s*दो|बनाना|বানাও|বানান|বানিয়ে\\s*দাও|banao)\\s*([^-:,;]{2,40})`,(m,n)=>`create a routine called ${n.replace(/^[\s:,]+|[\s:]+$/g,"").trim()}`),
RP(`${U0}([^-:,;]{2,40}?)\\s*(?:रूटीन|रूटिन|রুটিন|routine)\\s*(?:बनाओ|बना\\s*दो|বানাও|বানান|banao)${U1}`,(m,n)=>`create a routine called ${n.trim()}`),
RP(`${U0}(?:सब\\s*कुछ|सबकुछ|सारे\\s*स्विच|সবকিছু|সব\\s*সুইচ|sab\\s*kuch|shob\\s*kichu)${U1}`,"everything"),
RP(`${U0}(?:आधा|aadha|adha)\\s*(?:घंटा|घंटे|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti)${U1}`,"half an hour"),
RP(`${U0}(?:डेढ़|dedh|দেড়)\\s*(?:घंटा|घंटे|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti)${U1}`,"90 minutes"),
RP(`${U0}(?:एक|ek|এক)\\s*(?:घंटा|घंटे|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti|hour)${U1}`,"1 hour"),
RP(`${U0}(?:दो|দুই|dui)\\s*(?:घंटा|घंटे|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti|hours)${U1}`,"2 hours"),
RP(`${U0}(?:तीन|teen|তিন|tin)\\s*(?:घंटे?|ghant[ae]?|ঘণ্টা?|ghonta|hours?)${U1}`,"3 hours"),
RP(`${U0}(?:दस|das|দশ|dosh)\\s*(?:मिनट|minat|minit|মিনিট|minutes?|mins?)${U1}`,"10 minutes"),
RP(`${U0}(?:पांच|पाँच|paanch|panch|পাঁচ|panch)\\s*(?:मिनट|minat|minit|মিনিট|minutes?|mins?)${U1}`,"5 minutes"),
RP(`${U0}(?:पंद्रह|pandrah|পনেরো|ponero)\\s*(?:मिनट|minat|মিনিট|minutes?)${U1}`,"15 minutes"),
RP(`${U0}(?:बीस|bees|বিশ|bish)\\s*(?:मिनट|minat|মিনিট|minutes?)${U1}`,"20 minutes"),
RP(`${U0}(?:तीस|tees|ত্রিশ|trish|tis)\\s*(?:मिनट|minat|মিনিট|minutes?)${U1}`,"30 minutes"),
RP(`${U0}(?:पैंतालीस|paintalis|পঁয়তাল্লিশ|ponyatalish)\\s*(?:मिनट|minat|মিনিট|minutes?)${U1}`,"45 minutes"),
RP(`${U0}(\\d+)\\s*(?:घंटे?|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti|hours?|hrs?)\\s*(?:के\\s*)?(?:बाद|baad|পরে?|pore|por)${U1}`,"in $1 hours"),
RP(`${U0}(\\d+)\\s*(?:मिनट|minat|minit|মিনিট|minutes?|mins?)\\s*(?:के\\s*)?(?:बाद|baad|পরে?|pore|por)${U1}`,"in $1 minutes"),
RP(`${U0}(\\d+)\\s*(?:मिनट|minat|মিনিট|minutes?|mins?)\\s*में${U1}`,"in $1 minutes"),
RP(`${U0}(\\d+)\\s*(?:सेकंड|sekand|সেকেন্ড|seconds?|secs?)\\s*(?:बाद|baad|পরে?|pore|por)${U1}`,"in $1 seconds"),
RP(`${U0}(?:रात|शाम|दोपहर|raat|shaam|dopahar|রাত|সন্ধ্যা|দুপুর|বিকেল)\\s*(\\d{1,2})(?::(\\d{2}))?\\s*(?:बजे|বাজে|টায়|টা|baje)?`,(m,h,mm)=>`at ${h}:${mm||"00"} pm`),
RP(`${U0}(?:सुबह|भोर|subah|সকাল|ভোর|sokal?e?)\\s*(\\d{1,2})(?::(\\d{2}))?\\s*(?:बजे|বাজে|টায়|টা|baje)?`,(m,h,mm)=>`at ${h}:${mm||"00"} am`),
RP(`${U0}(\\d{1,2})(?::(\\d{2}))?\\s*(?:बजे|বাজে|টায়|টা)\\s*(?:रात|शाम|raat|রাত|সন্ধ্যা)`,(m,h,mm)=>`at ${h}:${mm||"00"} pm`),
RP(`${U0}(\\d{1,2})(?::(\\d{2}))?\\s*(?:बजे|বাজে|টায়|টা)\\s*(?:सुबह|subah|সকাল)`,(m,h,mm)=>`at ${h}:${mm||"00"} am`),
RP(`${U0}(?:रोज|रोज़|प्रतिदिन|हर\\s*रोज|roj|pratidin|রোজ|প্রতিদিন)${U1}`,"every day"),
RP(`${U0}(?:सप्ताह\\s*के?\\s*दिन|हफ़्ते\\s*के?\\s*दिन|weekdays)${U1}`,"weekdays"),
RP(`${U0}(?:वीकेंड|सप्ताहांत|উইকেন্ড|weekends?)${U1}`,"weekends"),
];

const EXACT={};
const PRE={};
const add=(map,src,dst)=>{src.split("|").forEach(k=>{map[k]=dst})};
add(EXACT,"लाइट|লাইট|बत्ती|बत्ति|बल्ब|বাতি|বাল্ব|light|lite|batti|bati|baati|bulb","light");
add(EXACT,"पंखा|पंखी|फ्यान|ফ্যান|পাখা|পাখি|fan|pankha|pankhha|pakha|pakhha|pakhi","fan");
add(EXACT,"चालू|चालु|चलाओ|चला|ऑन|অন|চালু|on|chalu|chaloo","on");
add(EXACT,"बंद|ऑफ|অফ|বন্ধ|off|band|bandh|bund|bondho|bondh","off");
add(EXACT,"और|aur","and");
add(EXACT,"আর|এবং|তথা|ar|ebong","and");
add(EXACT,"ওটা|এটা|সেটা|ওটাকে|এটাকে|ota|oita|eita","it");
add(EXACT,"इसे|उसे|इसको|उसको|isko|usko|ise","it");
add(EXACT,"क्या|किस|কী|কি|kya","what");
add(EXACT,"है|हैं|আছে|ache|hai|hain","is");
add(EXACT,"कौन|কোন|কোনটা|kaun|kon","which");
add(EXACT,"कितने|कितना|কত|koto|kitna|kitne","how much");
add(EXACT,"कहाँ|कहां|কোথায়|kothay|kahan|kaha","where");
add(EXACT,"क्यों|কেন|keno|kyun|kyo","why");
add(EXACT,"कब|কখন|kab|kokhon","when");
add(EXACT,"कैसे|কেমন|kemon|kaise","how");
add(EXACT,"मत|mat","don't");
add(EXACT,"नहीं|नही|ना|না|nahi|nahin|na","don't");
add(EXACT,"सब|सबकुछ|सारे|সব|সবকিছু|sab|sob|shob|sabkuch","everything");
add(EXACT,"समय|टाइम|সময়|টাইম|time","time");
add(EXACT,"तापमान|তাপমাত্রা|temperature","temperature");
add(EXACT,"नमी|আর্দ্রতা|humidity","humidity");
add(EXACT,"स्टेटस|हालत|स्थिति|স্ট্যাটাস|অবস্থা|status","status");
add(EXACT,"गैस|গ্যাস|gas","gas");
add(EXACT,"मोशन|हलचल|নড়াচড়া|মোশন|motion","motion");
add(EXACT,"रूटीन|रूटिन|রুটিন|routine|rutine","routine");
add(EXACT,"सुबह|ভোর|subah","am");
add(EXACT,"रात|রাত|raat","pm");
add(EXACT,"शाम|सन्ध्यা|shaam","pm");
add(EXACT,"दोपहर|দুপুর|dupur|dopahar","pm");
add(EXACT,"बिकेल|bikele","pm");
add(EXACT,"सोमवार|सोम|সোমবার|সোম|somwar|sombar|monday","monday");
add(EXACT,"मंगलवार|मंगल|মঙ্গলবার|মঙ্গল|mongolbar|tuesday","tuesday");
add(EXACT,"बुधवार|बुध|বুধবার|বুধ|budhwar|budhbar|wednesday","wednesday");
add(EXACT,"गुरुवार|गुरु|बृहस्पतिवार|बृहस्पति|বৃহস্পতিবার|বৃহস্পতি|guruwar|thursday","thursday");
add(EXACT,"शुक्रवार|शुक्र|শুক্রবার|শুক্র|shukrawar|shukrobar|friday","friday");
add(EXACT,"शनिवार|शनि|শনিবার|শনি|shaniwar|shonibar|saturday","saturday");
add(EXACT,"रविवार|रवि|রবিবার|রবি|ravivar|ravibar|sunday","sunday");
add(EXACT,"करो|कर|कीजिए|करें|करना|करदो|कि|করো|কর|করুন|করেন|কোরো|কোর|করে|karo|kar|kardo|kariye|kijiye|koro|kor|korun|chalao|ki|কি","");
add(EXACT,"दाओ|दे|dao|de|dawa","");
add(EXACT,"जलाओ|जला|জ্বালাও|জ্বালা|জ্বালান|jalao|jala","on");
add(EXACT,"बुझाओ|बुझा|বুঝাও|বুঝা|নিভাও|নিভা|নিভিয়ে|নেভা|nivao|nivo|nivhe|neba|bujhao|bujha","off");
add(EXACT,"চালাও|চালান","on");
add(EXACT,"बनाओ|बना|बनाना|बनाइए|বানাও|বানান|বানা|তৈরি|banao|bana|banaiye|toiri","create");
add(EXACT,"मिटाओ|मिटा|মুছে|মুছো|মিটা|mitao|mucho|muchhe","delete");
add(EXACT,"रद्द|রদ্দ|radd","cancel");
add(EXACT,"थाक|থাক|thak|thaak","cancel");
add(EXACT,"দেখাও|dekhao|dikha","show");
add(EXACT,"बताओ|बता|বলো|batao|bolo","tell");
add(EXACT,"लिस्ट|লিস্ট|list","list");
add(EXACT,"टॉगल|টগল|toggle","toggle");
add(PRE,"जला|ज्बाल|জ্বাল","on");
add(PRE,"बुझा|बुझ|বুঝা|নিভ|নেভ","off");

function mapTok(w){
if(!w)return w;
const lw=w.toLowerCase();
if(EXACT[lw]!==undefined)return EXACT[lw];
for(const k in PRE){if(k.length>=3&&lw.startsWith(k))return PRE[k]}
return null;
}

// Mask configured switch names (case-insensitive, Unicode word bounds) so
// the dictionary below never translates a word the user chose as a name.
// e.g. a switch renamed to "পাখি" must reach the NLU as "পাখি", not "fan".
function nameMask(t,names){
const uniq=[...new Set((A(names)?names:[]).map(n=>String(n||"").trim().toLowerCase()).filter(Boolean))].sort((a,b)=>b.length-a.length);
if(!uniq.length||!t)return null;
const esc=s=>s.replace(/[.*+?^${}()|[\]\\]/g,"\\$&");
const pairs=[];
for(const n of uniq){
const re=new RegExp(`(?<![\\p{L}\\p{N}\\p{M}])${esc(n)}(?![\\p{L}\\p{N}\\p{M}])`,"giu");
t=t.replace(re,()=>{const s=`\uE000${pairs.length}\uE001`;pairs.push([s,n]);return s});
}
return pairs.length?{t,restore:x=>{for(const[s,n]of pairs)x=x.split(s).join(n);return x}}:null;
}

function toEnglish(raw,names){
let t=String(raw||"").trim();
if(!t)return null;
t=convDig(t);
const mask=nameMask(t,names);
if(mask)t=mask.t;
for(const[re,rep]of PH)t=typeof rep==="function"?t.replace(re,rep):t.replace(re,rep);
const parts=t.split(/(\s+)/);
const out=[];
for(let i=0;i<parts.length;i++){
const seg=parts[i];
if(!seg.trim()){out.push(seg);continue}
const m=/^([^\p{L}\p{N}\p{M}]*)([\s\S]*?)([^\p{L}\p{N}\p{M}]*)$/u.exec(seg);
const core=m?m[2]:seg;
const e1=m?m[1]:"",e2=m?m[3]:"";
let rep=mapTok(core);
if(rep===null)rep=BN_R.test(core)||HI_R.test(core)?core:core.toLowerCase();
out.push(e1+rep+e2);
}
t=out.join("").replace(/\s+/g," ").trim();
t=t.replace(/(?:^|(?<=\s))(?:am|pm)\s+(\d{1,2})(?::(\d{2}))?(?=\s|$)/g,(m,a,h,mm)=>`${h}:${mm||"00"} ${a}`);
t=t.replace(/\bwhat\s+(on|off)\s+is\b/gi,"what is $1");
if(mask)t=mask.restore(t);
return t||null;
}

function metaOf(t){
const h=r=>r.test(t);
return{
on:h(/\bon\b/),off:h(/\boff\b/),toggle:h(/\btoggle\b/),
everything:h(/\beverything\b|\ball\b/),
neg:h(/\bdon'?t\b/),remember:h(/\bremember\b/),forget:h(/\bforget\b/),
memList:h(/\bmemor|do you remember/),
status:h(/\bstatus\b/)||h(/\bwhat (?:is|are)?\s*on\b/)||h(/\bwhat(?:'s| is) on\b/),
onOffQ:h(/\b(?:on|off)\b[^?;!.]*\bor\b[^?;!.]*\b(?:on|off)\b/)&&h(/\?/),
time:h(/\bwhat time\b|\bthe time\b|^time$/),
question:h(/\b(?:where|what|which|how|who|why)\b/),
routine:h(/\broutine/),create:h(/\bcreate\b/),run:h(/\brun\b/),del:h(/\bdelete\b/),stop:h(/\b(?:stop|cancel)\b/),
routineList:h(/\broutine/)&&(h(/\blist\b|\bshow\b|\btell\b|\bwhat\b|\bwhich\b|\bhow many\b/))&&!h(/\bcreate\b|\brun\b|\bdelete\b|\bstop\b/),
onOff:h(/\b(?:on|off)\b/)
};
}

const T_HI={
on:["{n} चालू कर दिया।","ठीक है, {n} चालू।","{n} अब चालू है।"],
off:["{n} बंद कर दिया।","ठीक है, {n} बंद।","{n} अब बंद है।"],
tog:["{n} टॉगल कर दिया।","{n} की स्थिति बदल दी।"],
allOff:["सब बंद कर दिया।","सब कुछ बंद।"],
askOn:["क्या मैं सब आठों स्विच चालू कर दूँ?","सब आठ चालू करने हैं? हाँ कहें।"],
doneOn:["सब आठों चालू कर दिए।"],
tAOnD:["सब आठों स्विच {d} में चालू होंगे।"],
canC:["कोई बात नहीं, कुछ नहीं छुआ।","रद्द कर दिया।"],
exp:["बहुत देर हो गई, कुछ नहीं किया।"],
neg:["छोड़ दिया, कुछ नहीं छुआ।","जैसा था वैसा ही रहने दिया।"],
which:["कौन सा स्विच?","किसे चालू या बंद करूँ?"],
tSet:["{n} {a} हो जाएगा {d} में।","{d} में {n} {a}।"],
tCan:["टाइमर रद्द कर दिया।","टाइमर हटा दिया।"],
time:["अभी समय {t} है।","समय {t} हुआ।"],
fb:["मैं समझ नहीं पाया। जैसे: पंखा चालू करो, लाइट बंद करो।"],
statusAll:["सारे स्विच बंद हैं।"],
statusOn:["चालू: {l}।"],
statusUn:["स्विच की स्थिति पता नहीं।"],
memAdd:["याद रख लिया: {t}।","ठीक है, याद रखूँगा: {t}।"],
memDel:["भूल गया।","मिटा दिया।"],
memNone:["अभी कुछ याद नहीं है। याद रखो कहें, मैं रख लूँगा।"],
memList:["मुझे {n} बातें याद हैं: {l}।"],
memRecall:["आपने कहा था: {t}।","मेरी याद से: {t}।"],
rSaved:["रूटीन '{n}' सेव कर दिया: {s}।"],
rSched:" यह {d} {t} को चलेगा।",
rRun:["रूटीन '{n}' चालू कर दिया।"],
rDel:["रूटीन '{n}' हटा दिया।"],
rStop:["रूटीन रोक दिया।"],
rNoStop:["कोई रूटीन नहीं चल रहा।"],
rList:["आपकी {n} रूटीन: {l}।"],
rNone:["अभी कोई रूटीन नहीं है। रूटीन बनाओ कहें या Settings में जोड़ें।"],
made:["मैं जून हूँ। मुझे अरित्र साहा ने बनाया, जो 'हृक' कहलाते हैं।","मेरे निर्माता अरित्र साहा हैं, जो 'हृक' नाम से जाने जाते हैं।"],
secret:"पासवर्ड, पिन या कीज़ कुछ भी मैं याद नहीं रखती।",
voiceMissing:"(इस फ़ोन में हिंदी आवाज़ नहीं है, इसलिए यह जवाब बोल नहीं पाऊँगी।)",
confirmBtn:"सभी 8 चालू करें",cancelBtn:"रद्द करें",confirmBtnT:"सभी 8 शेड्यूल करें",
and:"और",every:"रोज़",wk:"हफ़्ते के दिन",we:"वीकेंड",
days:["सोम","मंगल","बुध","गुरु","शुक्र","शनि","रवि"],
hr:"घंटा",hrs:"घंटे",min:"मिनट",sec:"सेकंड",
slot:["भोर","सुबह","दोपहर","शाम","रात"],
wait:"रुको",alloff:"सब बंद",
toStr:{on:"चालू",off:"बंद"}
};
const T_BN={
on:["{n} চালু করলাম।","ঠিক আছে, {n} চালু।","{n} এখন চালু।"],
off:["{n} বন্ধ করলাম।","ঠিক আছে, {n} বন্ধ।","{n} এখন বন্ধ।"],
tog:["{n} টগল করলাম।","{n} এর অবস্থা বদলে দিলাম।"],
allOff:["সব বন্ধ করলাম।","সবকিছু বন্ধ।"],
askOn:["সব ৮টা সুইচ চালু করব?","সব আটটা চালু করতে বলো?"],
doneOn:["সব আটটা চালু করলাম।"],
tAOnD:["সব আটটা সুইচ {d} পরে চালু হবে।"],
canC:["ঠিক আছে, কিছু করিনি।","বাতিল করলাম।"],
exp:["অনেক দেরি হয়ে গেছে, কিছু করিনি।"],
neg:["ছেড়ে দিলাম, কিছু ছুঁচি না।","যেমন ছিল তেমনই রাখলাম।"],
which:["কোন সুইচ?","কোনটা চালু বা বন্ধ করব?"],
tSet:["{d} পরে {n} {a} হবে।","{n} {a} হবে {d} পরে।"],
tCan:["টাইমার বাতিল করলাম।","টাইমার মুছে দিলাম।"],
time:["এখন সময় {t}।","সময় হয়েছে {t}।"],
fb:["বুঝতে পারিনি। যেমন: পাখা চালু করো, লাইট বন্ধ করো।"],
statusAll:["সব সুইচ বন্ধ।"],
statusOn:["চালু: {l}।"],
statusUn:["সুইচের অবস্থা জানি না।"],
memAdd:["মনে রাখলাম: {t}।","ঠিক আছে, মনে রাখব: {t}।"],
memDel:["ভুলে গেলাম।","মুছে দিলাম।"],
memNone:["এখনো কিছু মনে নেই। 'মনে রেখো' বললে রেখে দেব।"],
memList:["আমার {n} টা কথা মনে আছে: {l}।"],
memRecall:["তুমি বলেছিলে: {t}।","আমার মনে পড়ছে: {t}।"],
rSaved:["রুটিন '{n}' সেভ করলাম: {s}।"],
rSched:" এটা {d} {t} এ চলবে।",
rRun:["রুটিন '{n}' চালু করলাম।"],
rDel:["রুটিন '{n}' মুছে দিলাম।"],
rStop:["রুটিন থামিয়ে দিলাম।"],
rNoStop:["কোনো রুটিন চলছে না।"],
rList:["তোমার {n} টা রুটিন: {l}।"],
rNone:["এখনো কোনো রুটিন নেই। 'রুটিন বানাও' বলো বা Settings এ যোগ করো।"],
made:["আমি জুন। আমাকে বানিয়েছেন অরিত্র সাহা, যিনি 'হৃক' নামে পরিচিত।","আমার নির্মাতা অরিত্র সাহা, যিনি 'হৃক' নামে পরিচিত।"],
secret:"পাসওয়ার্ড, পিন বা কি কিছুই আমি মনে রাখি না।",
voiceMissing:"(এই ফোনে বাংলা ভয়েস নেই, তাই এই উত্তরটা পড়ে শোনাতে পারছি না।)",
confirmBtn:"সব ৮টি চালু করো",cancelBtn:"বাতিল",confirmBtnT:"সব ৮টি শিডিউল করো",
and:"এবং",every:"রোজ",wk:"সপ্তাহের দিনগুলো",we:"উইকেন্ড",
days:["সোম","মঙ্গল","বুধ","বৃহঃ","শুক্র","শনি","রবি"],
hr:"ঘণ্টা",hrs:"ঘণ্টা",min:"মিনিট",sec:"সেকেন্ড",
slot:["ভোর","সকাল","দুপুর","বিকেল","রাত"],
wait:"অপেক্ষা",alloff:"সব বন্ধ",
toStr:{on:"চালু",off:"বন্ধ"}
};

const vc={};
const T_of=l=>l==="hi"?T_HI:T_BN;
function pickL(l,k){const a=T_of(l)[k];vc[l+k]=((vc[l+k]??-1)+1)%a.length;return a[vc[l+k]]}
const fill=(s,p)=>s.replace(/\{(\w+)\}/g,(_,x)=>p&&p[x]!==undefined?p[x]:"");
function numL(n,l){n=String(n);return l==="bn"?n.replace(/\d/g,d=>BND[+d]):l==="hi"?n.replace(/\d/g,d=>HID[+d]):n}
function formatDur(sec,l){
const T=T_of(l),n=Math.max(0,Math.round(+sec||0));
const p=[];
const h=Math.floor(n/3600),m=Math.floor((n%3600)/60),s=n%60;
if(h)p.push(`${numL(h,l)} ${h===1?T.hr:T.hrs}`);
if(m)p.push(`${numL(m,l)} ${T.min}`);
if(!p.length)p.push(`${numL(s,l)} ${T.sec}`);
return p.join(" ");
}
function daysDescL(d,l){
const T=T_of(l);
if(d==null||d===127)return T.every;
if(d===31)return T.wk;
if(d===96)return T.we;
const o=[];
for(let i=0;i<7;i++)if(d&(1<<i))o.push(T.days[i]);
return o.join(", ");
}
function fmt12L(t,l){
const[h,m]=t.split(":").map(Number);
const T=T_of(l);
const slot=h<5?4:h<12?1:h<16?2:h<19?3:4;
const h12=h%12||12;
return`${T.slot[slot]} ${numL(String(h12),l)}:${numL(String(m).padStart(2,"0"),l)}`;
}
const jnL=(xs,l)=>{const T=T_of(l);return xs.length<2?xs[0]||"":xs.length<3?`${xs[0]} ${T.and} ${xs[1]}`:`${xs.slice(0,-1).join(", ")} ${T.and} ${xs[xs.length-1]}`};
const namesOf=ctx=>A(ctx&&ctx.names)&&ctx.names.length===8?ctx.names:[...DEF];
const nmOf=(ctx,i)=>String((namesOf(ctx)[i]||DEF[i]||"").trim())||`Switch ${i+1}`;
function describeStepsL(steps,ctx,l){
const T=T_of(l);
return steps.map(s=>s.wait?`${formatDur(s.wait,l)} ${T.wait}`:s.ch===0?T.alloff:`${nmOf(ctx,s.ch-1)} ${T.toStr[s.act?"on":"off"]}`).join(", ");
}

function creatorQ(t){
return/किसने[\s\S]*?बनाया|तुम्हें\s*किसने\s*बनाया|(?:तुम्हारे?|अपने)\s*(?:मालिक|निर्माता|सृष्टिकर्ता)|किसने\s*बनाई|কে\s*তোমাকে\s*বানিয়েছে|তোমার\s*(?:নির্মাতা|স্রষ্টা)|kisne\s*banaya|tumhe\s*kisne\s*banaya|tomake\s*ke\s*banie?c?he|ke\s*tomake\s*banie?c?he|tomar\s*(?:nirmata|sroshtha|maker)|who\s+made\s+you/i.test(t);
}
function confirmW(t,l){
const s=t.trim();
if(l==="hi")return/^(?:हाँ|हां|हाँ\s*जी|जी|हाँ\s*करो|हाँ\s*कर\s*दो|कर\s*दो|करदो|ओके|ओक|ठीक\s*है|चलो|हाँ\s*ज़रूर|yes|ok|okay|haan|han|kardo|theek|chalo)[\s।!.,]*$/i.test(s);
return/^(?:হ্যাঁ|হাঁ|হ্যাঁ\s*করো|হ্যাঁ\s*করে\s*দাও|করো|করে\s*দাও|ঠিক\s*আছে|আচ্ছা|ওকে|হ্যাঁ\s*জি|yes|ok|okay|hyye|hyan|koro|kore\s*dao|thik\s*ache|achha)[\s।!.,]*$/i.test(s);
}
function cancelW(t,l){
const s=t.trim();
if(l==="hi")return/^(?:नहीं|नही|ना|ना\s*ना|मत\s*करो|मत\s*कर|रद्द|रद्द\s*करो|छोड़ो|नो|no|nahi|nahin|na|mat\s*karo|cancel|radd|chhodo)[\s।!.,]*$/i.test(s);
return/^(?:না|না\s*না|না\s*থাক|থাক|মানা|মানা\s*করো|বাদ\s*দাও|রদ্দ|রদ্দ\s*করো|নো|no|na|na\s*thak|thak|mana|bad\s*dao|cancel)[\s।!.,]*$/i.test(s);
}

const MEMCUT=[
new RegExp(`${U0}\u092F\u093E\u0926\\s*\u0930\u0916(?:\u094B|\u0928\u093E|\u093F\u094F|\u0942\u0901)${U1}|yaad\\s*rakh(?:na|o)?${U1}|${U0}\u09AE\u09A8\u09C7\\s*\u09B0(?:\u0996\u09CB|\u09BE\u0996\u09CB|\u09BE\u0996\u09A8|\u09C7\u0996\u09CB)${U1}|mon\\s*e?\\s*rakho${U1}`,"i"),
new RegExp(`${U0}remember(?:\\s+(?:that|this|it))?${U1}`,"i"),
];
function memTextRaw(raw){
for(const re of MEMCUT){
const m=re.exec(raw);
if(m)return raw.slice(m.index+m[0].length).replace(/^[\s,:;।-]+/,"").trim()||null;
}
return null;
}

function recallFrom(ctx,raw,norm){
const mem=A(ctx&&ctx.memories)?ctx.memories.map(x=>String(x||"").trim()).filter(x=>x):[];
if(!mem.length)return null;
const strip=t=>t.toLowerCase().replace(/(?:\b|(?<=[\s]))(?:where|what|which|how|who|why|is|are|the|a|an|my|me|did|i|you|do|does|know|tell|about|it|hai|hain|ache|kya|ki|kothay|kahan|है|कहाँ|আছে|কী|কোথায়)\b/g," ");
for(const src of[raw,norm]){
const toks=strip(src).split(/[^\p{L}\p{N}\p{M}]+/u).filter(w=>w&&w.length>=3);
if(!toks.length)continue;
let best=-1,bs=0;
mem.forEach((x,i)=>{const xl=x.toLowerCase();let sc=0;toks.forEach(w=>{xl.includes(w)&&sc++});if(sc>bs){bs=sc;best=i}});
if(best>=0)return mem[best];
}
return null;
}

function render(out,meta,ctx,lang){
const T=T_of(lang),l=lang;
const F=(k,p)=>fill(pickL(l,k),p);
if(meta&&meta.creator)return{text:pickL(l,"made"),confirmLabel:"",cancelLabel:""};
if(out.needsConfirmation){
const pc=out.memory&&out.memory.pendingConfirm;
if(pc&&pc.type==="timer_all_on")return{text:F("tAOnD",{d:formatDur(pc.seconds,l)}),confirmLabel:T.confirmBtnT,cancelLabel:T.cancelBtn};
return{text:F("askOn"),confirmLabel:T.confirmBtn,cancelLabel:T.cancelBtn};
}
const acts=A(out&&out.actions)?out.actions:[];
const reps=[];
const sw={},al=[];
for(const a of acts){
if(a.type==="switch"){(sw[a.action]=sw[a.action]||[]).push(a.idx)}
else if(a.type==="all_switches"){al.push(a.action)}
else if(a.type==="memory_add")reps.push(F("memAdd",{t:meta&&meta.memTextRaw?meta.memTextRaw:a.text}));
else if(a.type==="memory_del")reps.push(F("memDel")+(ctx&&A(ctx.memories)&&ctx.memories[a.idx]?` (${ctx.memories[a.idx]})`:""));
else if(a.type==="memory_del_last")reps.push(F("memDel")+(ctx&&A(ctx.memories)&&ctx.memories.length?` (${ctx.memories[ctx.memories.length-1]})`:""));
else if(a.type==="routine_save")reps.push(F("rSaved",{n:a.name,s:describeStepsL(a.steps||[],ctx,l)})+(a.time?fill(T.rSched,{d:daysDescL(a.days,l),t:fmt12L(a.time,l)}):""));
else if(a.type==="routine_run")reps.push(F("rRun",{n:ctx&&A(ctx.routines)&&ctx.routines[a.slot]?String(ctx.routines[a.slot].name||""):""}));
else if(a.type==="routine_delete")reps.push(F("rDel",{n:ctx&&A(ctx.routines)&&ctx.routines[a.slot]?String(ctx.routines[a.slot].name||""):""}));
else if(a.type==="routine_stop")reps.push(F("rStop"));
else if(a.type==="timer_set")reps.push(F("tSet",{n:a.target===9?(l==="hi"?"सब":"সব"):nmOf(ctx,a.target-1),a:a.action?T.toStr.on:T.toStr.off,d:formatDur(a.seconds,l)}));
else if(a.type==="timer_cancel"||a.type==="timer_cancel_all")reps.push(F("tCan"));
}
for(const k of["turn_on","turn_off","toggle"]){
const xs=sw[k]||[];
if(xs.length)reps.push(F(k==="toggle"?"tog":k==="turn_on"?"on":"off",{n:jnL(xs.map(x=>nmOf(ctx,x)),l)}));
}
for(const a of al){
if(a==="turn_off")reps.push(F("allOff"));
else if(a==="turn_on")reps.push(F("doneOn"));
}
if(reps.length)return{text:reps.join(" "),confirmLabel:"",cancelLabel:""};
if(meta){
if(meta.confirmMapped)return{text:meta.confirmMapped==="yes"?F("exp"):F("canC"),confirmLabel:"",cancelLabel:""};
if(meta.time){
const now=ctx&&ctx.now instanceof Date?ctx.now:new Date();
const h=now.getHours(),m=now.getMinutes();
const t12=`${numL(String(h%12||12),l)}:${numL(String(m).padStart(2,"0"),l)} ${h>=12?"PM":"AM"}`;
return{text:F("time",{t:t12}),confirmLabel:"",cancelLabel:""};
}
if(meta.memList){
const mem=(ctx&&ctx.memories||[]).map(x=>String(x||"").trim()).filter(x=>x);
if(!mem.length)return{text:F("memNone"),confirmLabel:"",cancelLabel:""};
return{text:F("memList",{n:numL(mem.length,l),l:mem.slice(0,10).map((x,i)=>`${numL(i+1,l)}) ${x}`).join("; ")}),confirmLabel:"",cancelLabel:""};
}
if(meta.recall&&meta.recallText)return{text:F("memRecall",{t:meta.recallText}),confirmLabel:"",cancelLabel:""};
if(meta.status||meta.onOffQ){
// onOffQ: "লাইট চালু আছে না বন্ধ?"-style on/off-or questions (B4).
const rl=ctx&&A(ctx.relays)&&ctx.relays.length===8?ctx.relays:Array(8).fill(null);
const on=[];let known=0;
rl.forEach((v,i)=>{if(v===true)on.push(nmOf(ctx,i));if(v===true||v===false)known++});
if(!known)return{text:F("statusUn"),confirmLabel:"",cancelLabel:""};
return{text:on.length?F("statusOn",{l:jnL(on,l)}):F("statusAll"),confirmLabel:"",cancelLabel:""};
}
if(meta.routineList){
const rt=(ctx&&ctx.routines||[]).filter(r=>r);
if(!rt.length)return{text:F("rNone"),confirmLabel:"",cancelLabel:""};
return{text:F("rList",{n:numL(rt.length,l),l:rt.map(r=>r.name).join(", ")}),confirmLabel:"",cancelLabel:""};
}
if(meta.stop&&meta.routine)return{text:F("rNoStop"),confirmLabel:"",cancelLabel:""};
if(meta.neg)return{text:F("neg"),confirmLabel:"",cancelLabel:""};
if(meta.onOff)return{text:F("which"),confirmLabel:"",cancelLabel:""};
}
if(out.handled)return{text:out.reply,confirmLabel:"",cancelLabel:""};
return{text:F("fb"),confirmLabel:"",cancelLabel:""};
}

function route(raw,ctx){
const d=detect(raw);
const base={lang:d.lang,script:d.script};
const mem=ctx&&ctx.memory;
if(mem&&mem.pendingConfirm){
// single yes/no words (native or Latin) may not be detectable; try both languages.
// English-detected words the engine already handles stay on the English path.
const t2=String(raw||"").trim().toLowerCase().replace(/[.!?,;:\u0964]+$/,"");
// R_CFM/R_CAN live inside june_nlu.js's IIFE, so the engine exposes its
// exact confirm/cancel word lists for this guard (bug B3: typeof checks on
// those consts were always "undefined", so English "yes"/"no" replies came
// back in Hindi or Bengali).
const enH=typeof G!=="undefined"&&G.RyvoNLU&&typeof G.RyvoNLU.isConfirmWord==="function"?G.RyvoNLU.isConfirmWord(t2):false,enC=typeof G!=="undefined"&&G.RyvoNLU&&typeof G.RyvoNLU.isCancelWord==="function"?G.RyvoNLU.isCancelWord(t2):false;
if(!(d.lang==="en"&&(enH||enC))){
for(const l of["hi","bn"]){
if(confirmW(raw,l))return{lang:l,script:d.script,text:"yes",meta:{confirmMapped:"yes"}};
if(cancelW(raw,l))return{lang:l,script:d.script,text:"cancel",meta:{confirmMapped:"cancel"}};
}
}
}
if(d.lang==="en")return{...base,text:String(raw||"").trim(),meta:null};
if(creatorQ(raw))return{...base,text:"who made you",meta:{creator:true}};
const norm=toEnglish(raw,namesOf(ctx));
if(!norm)return{...base,text:null,meta:null};
const m=metaOf(norm);
if(m.remember)m.memTextRaw=memTextRaw(raw)||norm.replace(/^.*?\bremember\b(?:\s+(?:that|this|it))?[\s,:]*/,"").trim();
if(m.question&&!m.on&&!m.off&&!m.everything&&!m.remember&&!m.forget&&!m.routine&&!m.status&&!m.neg&&!m.time&&!m.memList){
const rc=recallFrom(ctx,raw,norm);
if(rc){m.recall=true;m.recallText=rc}
}
return{...base,text:norm,meta:m};
}

G.RyvoLang={detect,toEnglish,metaOf,render,route,creatorQ,confirmW,cancelW,formatDur,daysDescL,fmt12L,numL,voiceNote:l=>T_of(l).voiceMissing,secretRefusal:l=>l==="hi"?T_HI.secret:l==="bn"?T_BN.secret:"I won't store passwords or keys in my memory.",CREATOR:"Aritra Saha (Hrik)"};
})(typeof globalThis!=="undefined"?globalThis:window);

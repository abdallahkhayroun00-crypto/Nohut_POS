const url = Deno.env.get("SUPABASE_URL")!;
const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const headers = {"Access-Control-Allow-Origin":"https://nohutfalafel.github.io","Access-Control-Allow-Headers":"authorization, content-type, apikey","Access-Control-Allow-Methods":"POST, OPTIONS","Cache-Control":"no-store"};
const send=(data:unknown,status=200)=>Response.json(data,{status,headers});
const names=new Set(["Vegan Dürüm","Falafel Dürüm","Patates Dürüm","Nohut Özel Dürüm","Patatesli Patlıcanlı Falafel Dürüm","Patatesli Falafel Dürüm","Falafel Porsiyon","Vegan Özel Tabağı","Nohut Özel Tabağı","Beyrut Tabağı","Bakla Tabağı","Yoğurtlu Bakla Tabağı","Tereyağlı Fatte","Patlıcanlı Fatte","Tereyağında Kuruyemişli Fatte","Kavurmalı Fatte","Sade Humus","Kuruyemişli Humus","Pancarlı Humus","Mütebbel","Babagannuş","Muhammara","Karışık Meze Tabağı","1 Adet Falafel","İçli Köfte (1 Adet)","Kibbe (3 Adet)","Kıymalı Sembusek (4 Adet)","Ispanaklı Sembusek (4 Adet)","Peynirli Sembusek (4 Adet)","Sarma (6 Adet)","Patates Kızartması","Patlıcan Kızartması","Falafel Salatası","Tabbule","Fettuş","Layali Lübnan","Şambali Tatlısı","Tahinli Muhallebi","Büyük Ayran","Küçük Ayran","Niğde Gazozu","Çamlıca Gazoz","Beypazarı Maden Suyu","Beypazarı Mandalina Aromalı Maden Suyu","Şişe Cola Turka","Kutu Cola Turka","Doğanay Acılı Şalgam","Doğanay Acısız Şalgam","Didi Limon Aromalı Soğuk Çay","Didi Çilek Aromalı Soğuk Çay","Didi Şeftali Aromalı Soğuk Çay","Sarıyer Portakal Aromalı Gazoz","Sarıyer Mandalina Aromalı Gazoz","Su","Çay"]);
Deno.serve(async req=>{
 if(req.method==="OPTIONS")return new Response(null,{headers});
 if(req.method!=="POST"||!req.headers.get("content-type")?.startsWith("application/json"))return send({},400);
 try{
 const body=await req.text();
 if(body.length>10000)return send({},413);
 const input=JSON.parse(body);
 const {action,slot,token}=input;
 const p:Record<string,unknown>={action};
 if(["list","confirmed","declined","cancelled","accept","reject"].includes(action)){
   const jwt=req.headers.get("Authorization")||"";
   if(!jwt.startsWith("Bearer "))return send({},403);
   const u=await fetch(url+"/auth/v1/user",{headers:{apikey:key,Authorization:jwt}});
   if(!u.ok)return send({},403);
   const user=await u.json();
   const claims=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(jwt.split(".")[1].replaceAll("-","+").replaceAll("_","/")),s=>s.charCodeAt(0))));
   if(!user.id||claims.sub!==user.id||claims.aal!=="aal2"||!user.factors?.some((f:any)=>f.status==="verified"))return send({},403);
   Object.assign(p,{actor:user.id,revision:input.revision,id:input.id,reference:input.reference});
 }else{
   if(!["create","status","availability","referenceStatus","lookup","edit","editAvailability","cancel","find","link"].includes(action))return send({},400);
   // Owner 2026-12-18: the guest finds a booking with ONE of reservation
   // number or phone; the phone also lists older bookings. Rate limited in SQL.
   // A restaurant-made booking (NF-XXXX) without a phone: the guest links one.
   if(action==="link"){
    if(typeof input.ref!=="string"||!/^NF-[A-Z2-9]{4}$/.test(input.ref)||typeof input.phone!=="string"||!/^\+[1-9]\d{7,14}$/.test(input.phone))return send({},400);
    const source=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(key+(req.headers.get("cf-connecting-ip")||req.headers.get("x-forwarded-for")?.split(",")[0]||"other")))),v=>v.toString(16).padStart(2,"0")).join("");
    const r=await fetch(url+"/rest/v1/rpc/nohut_staff_reservation_link_v1",{method:"POST",headers:{apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json"},body:JSON.stringify({p:{ref:input.ref,phone:input.phone,source}})});
    if(!r.ok)return send({error:"invalid"},409);
    const out=await r.json();return send(out,out.error?409:200);
   }
   if(action==="find"){
    const ref=typeof input.ref==="string"&&input.ref?input.ref:"",phone=typeof input.phone==="string"&&input.phone?input.phone:"";
    if((ref==="")===(phone===""))return send({},400);
    if(ref&&!/^([A-F0-9]{8}|NF-[A-Z2-9]{4})$/.test(ref))return send({},400);
    if(phone&&!/^\+[1-9]\d{7,14}$/.test(phone))return send({},400);
    const source=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(key+(req.headers.get("cf-connecting-ip")||req.headers.get("x-forwarded-for")?.split(",")[0]||"other")))),v=>v.toString(16).padStart(2,"0")).join("");
    const r=await fetch(url+"/rest/v1/rpc/nohut_reservation_find_v2",{method:"POST",headers:{apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json"},body:JSON.stringify({p:{ref,phone,source}})});
    if(!r.ok)return send({error:"invalid"},409);
    const out=await r.json();return send(out,out.error?409:200);
   }
   
   if(["referenceStatus","lookup","edit","cancel","editAvailability"].includes(action)){
    if(action==="referenceStatus"&&typeof input.phone==="string"&&/^\+[1-9]\d{7,14}$/.test(input.phone)){delete input.ref}
    else {if(typeof input.ref!=="string"||!/^[A-F0-9]{8}$/.test(input.ref))return send({},400);if(action==="referenceStatus")delete input.phone;}if(action!=="referenceStatus"&&(!/^\+[1-9]\d{7,14}$/.test(input.phone)||typeof input.phone!=="string"))return send({},400);
    const source=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(key+(req.headers.get("cf-connecting-ip")||req.headers.get("x-forwarded-for")?.split(",")[0]||"other")))),v=>v.toString(16).padStart(2,"0")).join("");
    Object.assign(p,{ref:input.ref,phone:input.phone,revision:input.revision,source});
   }
   if(["create","availability","edit","editAvailability"].includes(action)){
    if(typeof slot!=="string"||!/^\d{4}-\d{2}-\d{2}T\d\d:\d\d$/.test(slot))return send({},400);
    p.slot=slot;
   }
   if(["create","status"].includes(action)){
    if(typeof token!=="string"||! /^[a-f0-9]{64}$/.test(token))return send({},400);
    p.hash=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(token))),v=>v.toString(16).padStart(2,"0")).join("");
   }
   if(action==="create"||action==="edit"){
    const {phone,party,tables,food,join}=input;const name=action==="edit"?"Guest Edit":input.name;
    if(typeof name!=="string"||!/^\p{L}[\p{L} .’'-]{1,87} \p{L}[\p{L}’'-]*$/u.test(name.trim())||typeof phone!=="string"||!/^\+[1-9]\d{7,14}$/.test(phone)||!Number.isInteger(party)||!Array.isArray(tables)||tables.length>5||!tables.every(Number.isInteger)||!Array.isArray(food)||!food.every(i=>names.has(i.name)&&Number.isInteger(i.qty)&&i.qty>0&&i.qty<=99))return send({},400);
    Object.assign(p,{name,phone,party,tables,join:join===true,food:food.map(({name,qty})=>({name,qty}))});
   }
 }
 const res=await fetch(url+"/rest/v1/rpc/"+(action==="referenceStatus"?"nohut_reference_status_v1":"nohut_reservation_v2"),{method:"POST",headers:{apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json"},body:JSON.stringify({p})});
 if(!res.ok){const err=await res.json();return send({error:["conflict","slot","limit","denied","reference","stale"].includes(err.message)?err.message:"invalid"},409)}
 const result=await res.json();return send(result,result.error?409:200);
 }catch{return send({},400)}
});
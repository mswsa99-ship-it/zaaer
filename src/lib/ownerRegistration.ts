export interface OwnerRegistrationDraft { full_name:string; name_ar:string }
export const emptyOwnerDraft=():OwnerRegistrationDraft=>({full_name:"",name_ar:""});
export function ownerPasswordProblem(password:string,confirm:string):string|null {
 if(new TextEncoder().encode(password).length>72)return "كلمة المرور أطول من 72 بايت.";
 if(password.length<12||!/[a-z]/.test(password)||!/[A-Z]/.test(password)||!/[0-9]/.test(password)||!Array.from(password).some(c=>"!@#$%^&*()_+={}[]:;,.?~-".includes(c))||/\s/.test(password))return "استخدم 12 حرفًا على الأقل، بحروف إنجليزية كبيرة وصغيرة وأرقام ورمز، دون مسافات.";
 return password!==confirm?"كلمتا المرور غير متطابقتين.":null;
}
export const OWNER_DRAFT_KEY="roomai.owner.registration.v1";
// RECONSTRUCTED (RoomAI UX lane E). The draft (owner and hotel names only, never a password) is kept so the confirmation link,
// which opens in a new tab, finds it again. It carries a time stamp and is dropped after 24 hours and at sign-out.
export const OWNER_DRAFT_TTL_MS=24*60*60*1000;
export interface DraftStore { getItem(k:string):string|null; setItem(k:string,v:string):void; removeItem(k:string):void }
export function saveOwnerDraft(store:DraftStore,d:OwnerRegistrationDraft,now:number=Date.now()):void {
 try{store.setItem(OWNER_DRAFT_KEY,JSON.stringify({d,at:now}));}catch{/* optional nonsecret draft */}
}
export function loadOwnerDraft(stores:DraftStore[],now:number=Date.now()):OwnerRegistrationDraft {
 for(const s of stores){
  try{
   const raw=JSON.parse(s.getItem(OWNER_DRAFT_KEY)??"null");
   const d=raw?.d??raw;
   if(raw&&typeof raw.at==="number"&&now-raw.at>OWNER_DRAFT_TTL_MS){try{s.removeItem(OWNER_DRAFT_KEY);}catch{/* ignore */}continue;}
   if(d&&typeof d.full_name==="string"&&d.full_name&&typeof d.name_ar==="string"){
    const out={full_name:d.full_name,name_ar:d.name_ar};
    if(!raw||typeof raw.at!=="number")saveOwnerDraft(s,out,now);   // an older untimed draft is re-saved with a time stamp (its 24 hours start now)
    return out;
   }
  }catch{/* unreadable draft: ignore */}
 }
 return emptyOwnerDraft();
}
export function clearOwnerDraft(stores:DraftStore[]):void { for(const s of stores){try{s.removeItem(OWNER_DRAFT_KEY);}catch{/* ignore */}} }
/** The e-mail confirmation return address. Only an absolute base path is trusted; a relative base (demo) gives undefined (the project Site URL). */
export function ownerConfirmRedirect(base:unknown,origin:string):string|undefined {
 if(typeof base!=="string"||!base.startsWith("/"))return undefined;
 try{return new URL("owner/register",new URL(base.endsWith("/")?base:base+"/",origin)).toString();}catch{return undefined;}
}

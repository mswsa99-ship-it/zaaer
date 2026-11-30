import {describe,it,expect} from "vitest";
import {settleProbes} from "../../src/lib/probes";
import {ownerPasswordProblem,emptyOwnerDraft} from "../../src/lib/ownerRegistration";
describe("owner registration password and nonsecret draft",()=>{
 it("requires long mixed case digits symbol and confirmation",()=>{for(const p of ["abcdef","abcdefgh1234!","ABCDEFGHI1234!","Abcdefghijkl!","Abcdefgh12345","Abcdefgh1234! "])expect(ownerPasswordProblem(p,p)).not.toBeNull();expect(ownerPasswordProblem("Abcdefgh1234!","different")).not.toBeNull();expect(ownerPasswordProblem("Abcdefgh1234!","Abcdefgh1234!")).toBeNull();});
 it("never puts credentials or codes in the saved owner draft",()=>{expect(Object.keys(emptyOwnerDraft()).sort()).toEqual(["full_name","name_ar"]);});
});
import {loadOwnerDraft,saveOwnerDraft,clearOwnerDraft,ownerConfirmRedirect,OWNER_DRAFT_TTL_MS,OWNER_DRAFT_KEY} from "../../src/lib/ownerRegistration";
const mem=()=>{const m=new Map<string,string>();return {getItem:(k:string)=>m.get(k)??null,setItem:(k:string,v:string)=>{m.set(k,v);},removeItem:(k:string)=>{m.delete(k);}};};
describe("owner registration draft that survives the confirmation link (lane E, reconstructed)",()=>{
 it("OR10 a saved draft is read back by a second tab; names only, with a time stamp",()=>{const s=mem();saveOwnerDraft(s,{full_name:"أحمد",name_ar:"فندق"},1000);expect(loadOwnerDraft([s],2000)).toEqual({full_name:"أحمد",name_ar:"فندق"});expect(Object.keys(JSON.parse(s.getItem(OWNER_DRAFT_KEY)!).d).sort()).toEqual(["full_name","name_ar"]);});
 it("OR11 a draft older than 24 hours is dropped and removed; one just inside is kept",()=>{const s=mem();saveOwnerDraft(s,{full_name:"أحمد",name_ar:"فندق"},0);expect(loadOwnerDraft([s],OWNER_DRAFT_TTL_MS)).toEqual({full_name:"أحمد",name_ar:"فندق"});expect(loadOwnerDraft([s],OWNER_DRAFT_TTL_MS+1)).toEqual({full_name:"",name_ar:""});expect(s.getItem(OWNER_DRAFT_KEY)).toBeNull();});
 it("OR12 clear removes it from every store; garbage is ignored; an older untimed draft is still read",()=>{const a=mem(),b=mem();saveOwnerDraft(a,{full_name:"س",name_ar:"ف"});b.setItem(OWNER_DRAFT_KEY,"{not json");clearOwnerDraft([a,b]);expect(a.getItem(OWNER_DRAFT_KEY)).toBeNull();expect(loadOwnerDraft([b])).toEqual({full_name:"",name_ar:""});const c=mem();c.setItem(OWNER_DRAFT_KEY,JSON.stringify({full_name:"س",name_ar:"ف"}));expect(loadOwnerDraft([c],5000).full_name).toBe("س");expect(JSON.parse(c.getItem(OWNER_DRAFT_KEY)!).at).toBe(5000);expect(loadOwnerDraft([c],5000+OWNER_DRAFT_TTL_MS+1).full_name).toBe("");});
 it("OR13 the confirmation return address: absolute base only, trailing slash added, relative base gives none",()=>{expect(ownerConfirmRedirect("/zaaer/","https://h.example")).toBe("https://h.example/zaaer/owner/register");expect(ownerConfirmRedirect("/zaaer","https://h.example")).toBe("https://h.example/zaaer/owner/register");expect(ownerConfirmRedirect("/","https://h.example")).toBe("https://h.example/owner/register");expect(ownerConfirmRedirect("./","https://h.example")).toBeUndefined();expect(ownerConfirmRedirect(undefined,"https://h.example")).toBeUndefined();});
 it("OR14 a rejecting or empty probe settles with its fallback, the other result is kept",async()=>{
  const fb=(e:unknown)=>({error:String(e)});const hf={ok:false};
  const r1=await settleProbes(Promise.reject(new Error("x")),Promise.resolve({ok:true}),fb,hf);expect(r1.settings.error).toContain("x");expect(r1.health).toEqual({ok:true});
  const r2=await settleProbes(Promise.resolve({data:1}),Promise.reject(new Error("y")),fb,hf);expect(r2).toEqual({settings:{data:1},health:hf});
  const r3=await settleProbes(Promise.resolve({data:1}),Promise.resolve(null),fb,hf);expect(r3.health).toBe(hf);});
});

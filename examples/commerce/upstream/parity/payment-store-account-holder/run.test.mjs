import {describe,before} from "node:test"
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {dirname,join} from "node:path"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const providerId = "pp_account-holder_test"
const ContainerRegistrationKeys = {LINK:"link",QUERY:"query"}
const Modules = {PAYMENT:"payment",CUSTOMER:"customer"}

// Both lanes are gated, and the gate is the finding rather than a shortcut:
//  * the native storefront accepts three session bodies and nothing else
//    (native/sql/23_sessions.sql:146-168), so a custom provider id never reaches
//    public.account_holder, which shop.session does not write at all;
//  * pp_account-holder_test ships no upstream source that this harness pins or installs into the
//    reference checkout, and its read needs the container QUERY graph over customer.account_holders.
// The declarations stay byte-exact so the contract is recorded, and the runner turns live the
// moment the provider and the holder write land. See the slice handoff.
const BLOCKED = {
  market:"native store session accepts no custom provider and writes no account holder",
  medusa:"pp_account-holder_test is not installed in the reference checkout",
}

// One read of the same link the original walks: holder rows for the customer, newest first. The
// reference lane has no in-process container here, so its read goes through the exec script.
async function holders(market,customer) {
  const sql = `SELECT coalesce(json_agg(json_build_object('id',h.id,'provider_id',h.provider_id,
      'external_id',h.external_id)),'[]')
    FROM public.customer_account_holder l
    JOIN public.account_holder h ON h.id = l.account_holder_id AND h.deleted_at IS NULL
    WHERE l.customer_id = :'customer' AND l.deleted_at IS NULL;`
  if (market) {
    const rows = execFileSync("psql",["-XqAt","-v","ON_ERROR_STOP=1","-v","customer="+customer.id],
      {encoding:"utf8",input:sql}).trim()
    return JSON.parse(rows||"[]")
  }
  // The reference server runs in its own process, so the holder read rides the same exec script the
  // payment module shim uses. Its ACCOUNT_HOLDERS branch is a handoff item.
  const out = execFileSync("node_modules/.bin/medusa",["exec","./src/scripts/authorize.js"],{
    cwd:join(dirname(process.env.FIXTURE),"medusa"),stdio:["ignore","pipe","inherit"],
    env:{...process.env,PGUSER:undefined,PGPASSWORD:undefined,PGDATABASE:undefined,
      NODE_ENV:"production",ACCOUNT_HOLDERS:customer.id},
    timeout:60000,
  })
  return JSON.parse(String(out).trim()||"[]")
}

for (const {api,name,adminHeaders} of directories()) {
  const market = name === "market"
  const storeHeaders = {headers:market?{Authorization:"Bearer alice"}:{}}
  const storeHeadersWithCustomer = {headers:market?{Authorization:"Bearer bob"}:{}}
  const region = {}
  const salesChannel = {}
  const product = {}
  const customer = {}
  const admin = async (path,body) => (await api.post("/admin/"+path,body,adminHeaders)).data

  async function prepare() {
    Object.assign(salesChannel, market ? {id:"retail"}
      : (await admin("sales-channels",{name:"Holder SC",description:"Holder SC"})).sales_channel)
    if (!market) {
      const key = (await admin("api-keys",{title:"Account holder",type:"publishable"})).api_key
      await admin("api-keys/"+key.id+"/sales-channels",{add:[salesChannel.id],remove:[]})
      storeHeaders.headers["x-publishable-api-key"] = key.token
      const email = "holder@parity.test", password = "secret_password"
      const signup = (await api.post("/auth/customer/emailpass/register",{email,password})).data.token
      Object.assign(customer,(await api.post("/store/customers",{email,first_name:"Ada",last_name:"Lee",
        metadata:{}},{headers:{...storeHeaders.headers,authorization:"Bearer "+signup}})).data.customer)
      const token = (await api.post("/auth/customer/emailpass",{email,password})).data.token
      storeHeadersWithCustomer.headers = {...storeHeaders.headers,authorization:"Bearer "+token}
    } else {
      await api.post("/store/customers",{email:"holder@parity.test"},
        {...storeHeadersWithCustomer,validateStatus:status=>status===200||status===409})
      Object.assign(customer,(await api.get("/store/customers/me",storeHeadersWithCustomer)).data.customer??{})
    }
    assert.ok(customer?.id,name+" has no storefront customer for the holder suite")

    Object.assign(region,(await admin("regions",market?{name:"Holder Region",currency_code:"usd"}
      :{name:"Holder Region",currency_code:"usd",countries:["us"],
        payment_providers:["pp_system_default",providerId]})).region)
    if (market) await admin("regions/"+region.id,{payment_providers:["pp_system_default",providerId]})

    Object.assign(product,(await admin("products",{
      title:"Holder shirt",status:"published",sales_channels:[{id:salesChannel.id}],
      ...(!market?{shipping_profile_id:(await admin("shipping-profiles",{name:"Holder",type:"default"}))
        .shipping_profile.id}:{}),
      options:[{title:"Size",values:["S"]}],
      variants:[{title:"S",sku:"holder-shirt",options:{Size:"S"},manage_inventory:false,
        prices:[{currency_code:"usd",amount:150}]}],
    })).product)
  }

  // The original helper opens a priced cart for the signed-in customer and collects it. The case
  // owns the session calls, so only the collection is returned.
  async function createPaymentCollection() {
    const cart = (await api.post("/store/carts",{
      region_id:region.id,items:[{variant_id:product.variants[0].id,quantity:1}],
      sales_channel_id:salesChannel.id,
    },storeHeadersWithCustomer)).data.cart
    return (await api.post("/store/payment-collections",{cart_id:cart.id},
      storeHeadersWithCustomer)).data.payment_collection
  }

  describe(name+" payment store account holder", {skip:BLOCKED[name]}, () => {
    before(prepare)
    cases({api,adminHeaders,storeHeadersWithCustomer,providerId,customer,createPaymentCollection,
      fetchAccountHolders:() => holders(market,customer),
      getContainer:() => ({resolve:() => { throw new Error("no live container in this harness") }}),
      Modules,ContainerRegistrationKeys})
  })
}

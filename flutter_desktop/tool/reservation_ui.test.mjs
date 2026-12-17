import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';

const source = readFileSync(new URL('../assets/reservasyon/index.html', import.meta.url),'utf8');
const script = source.split('<script>')[1].split('</script>')[0];
class Element {
  children=[]; style={}; value=''; classList={toggle(){}};
  append(child){this.children.push(child)}
  add(child){this.append(child)}
  replaceChildren(){this.children=[]}
  querySelectorAll(){return this.children}
  setAttribute(){}
  remove(){}
}
test('select a pair, apply a pre-order, request and confirm with a scoped token', async()=>{
  const fields=Object.fromEntries([...source.matchAll(/id="(\w+)"/g)].map(m=>[m[1],new Element()]));
  const calls=[];
  const fetch=async(url,request)=>{
    const input=JSON.parse(request.body);
    calls.push(input);
    return {ok:true,json:async()=>input.action==='availability'?{
      layout:{1:[.456,.13,.143,.135],2:[.255,.165,.13,.113],3:[.265,.424,.343,.174],4:[.261,.710,.346,.178],5:[.032,.676,.076,.148]},
      busy:[5],seats:{1:2,2:2,3:5,4:5,5:2},pairs:{'1+2':4,'3+4':8},
      menu:[{id:1,name:'Test',cents:1200}]
    }:{state:input.action==='reserve'?'pending':'confirmed',id:'NH-test',start:1800000000000,tables:[3,4],guests:8,items:'[]',total:2400}};
  };
  vm.runInNewContext(script,{document:{getElementById:id=>fields[id],createElement:()=>new Element()},
    location:{hash:''},history:{replaceState(){}},crypto,btoa,Option:Element,setInterval(){},fetch});
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(fields.room.children.length,5);
  assert.equal(fields.room.children[4].disabled,true);
  fields.people.value=8;
  fields.suggest.onclick();
  fields.merge.onclick();
  assert.equal(fields.submit.disabled,false);
  fields.menu.children[0].children[0].value=2;
  fields.guest.value='Test Guest';
  fields.phone.value='+900000000000';
  fields.channel.value='Telefon';
  await fields.form.onsubmit({preventDefault(){}});
  assert.deepEqual(calls[1].tables,[3,4]);
  assert.equal(calls[1].items[0].qty,2);
  assert.equal(fields.status.textContent,'Onay bekliyor');
  await fields.confirm.onclick();
  assert.equal(calls[1].token,calls[2].token);
  assert.equal(fields.status.textContent,'Onaylandı');
});

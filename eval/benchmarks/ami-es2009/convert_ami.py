import re, sys, xml.etree.ElementTree as ET
NS='{http://nite.sourceforge.net/}'
ROLE={'PM':'Project Manager','ID':'Industrial Designer','UI':'Interface Designer','ME':'Marketing Expert'}
meet=ET.parse('corpusResources/meetings.xml').getroot()
def info(obs):
    for m in meet.iter('meeting'):
        if m.get('observation')==obs:
            d,mo,y=m.get('dateOnly').split('-'); h,mi=m.get('startTime').split('h')
            return f"20{y}-{mo}-{d}T{int(h):02d}:{mi}:00Z", {s.get('nxt_agent'):ROLE[s.get('role')] for s in m.iter('speaker')}
def convert(obs, n, title_topic):
    start, roles = info(obs)
    segs=[]
    for agent in 'ABCD':
        words={}; order=[]
        for el in ET.parse(f'words/{obs}.{agent}.words.xml').getroot():
            wid=el.get(NS+'id'); order.append(wid); words[wid]=el
        idx={w:i for i,w in enumerate(order)}
        for s in ET.parse(f'segments/{obs}.{agent}.segments.xml').getroot():
            ch=s.find(NS+'child')
            if ch is None: continue
            ids=re.findall(r'id\(([^)]+)\)', ch.get('href'))
            a=idx[ids[0]]; b=idx[ids[-1]]
            toks=[]
            for wid in order[a:b+1]:
                el=words[wid]
                if el.tag!='w' or el.text is None: continue
                t=el.text
                if el.get('punc')=='true':
                    if toks: toks[-1]+=t
                elif t.lower() in ("'s","'re","'ve","'ll","'d","'m","n't") and toks: toks[-1]+=t
                else: toks.append(t)
            text=' '.join(toks).strip()
            if text: segs.append((float(s.get('transcriber_start')), agent, text))
    segs.sort(key=lambda x:(x[0],x[1]))
    out=[f"id: {obs}", f"title: AMI {obs} - remote control design meeting {n} of 4", f"started_at: {start}", "timezone: Europe/London", "---"]
    for t,a,text in segs:
        s=int(t); out.append(f"[{s//3600:02d}:{s%3600//60:02d}:{s%60:02d}] {roles[a]}: {text}")
    return '\n'.join(out)+'\n'
if __name__=='__main__':
    obs=sys.argv[1]; print(convert(obs, 'abcd'.index(obs[-1])+1, None), end='')

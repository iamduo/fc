"""Render the strategy's Markdown to a linked reading edition on the development Mac.

One page per level-two section. Run with ReportLab installed. Unknown link targets,
a missing local figure or a section too long for a page should fail the build.
"""
from pathlib import Path
from urllib.parse import unquote
from xml.sax.saxutils import escape, quoteattr
import os
import re

from reportlab.lib.colors import HexColor
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.utils import ImageReader
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen.canvas import Canvas
from reportlab.platypus import Paragraph

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'Film-Computer-Strategy.md'
OUT = ROOT / 'output/pdf' / (SOURCE.stem+'.pdf')
W,H = 620,848
X,RIGHT = 46,W-46
WIDTH = RIGHT-X
INK, MUTED = '#182D2B','#49635F'
LEAF, COPPER = '#085B53','#91471D'
HAIR, SKY, SAND, SHEET = '#C4CFCA','#E5F0EC','#F6F2EA','#FFFDF9'
AREA = ['Overview','Product','Architecture','01   /   Material science','01   /   Material science',
        '02   /   Film rendering','02   /   Film rendering','03   /   Photographic intelligence',
        '03   /   Photographic intelligence','Study design','Comparators','Validation','Validation',
        'Distribution','Program','Stock priorities','Slide rendering','Stock history',
        'Experiments','Governance']
FRACTIONS = {1:(.217,.315,.468),3:(.246,.754),4:(.25,.75),6:(.2,.8),
             7:(.239,.342,.419),8:(.295,.41,.295),9:(.235,.40,.365),
             11:(.214,.361,.425),12:(.24,.76),13:(.257,.743),14:(.24,.76),
             15:(.19,.27,.27,.27),16:(.29,.71),17:(.262,.738),20:(.409,.591)}
MD = SOURCE.read_text()
PAGES = re.split(r'(?m)^## ',MD)
TITLES = [p.splitlines()[0].removeprefix('# ') for p in PAGES]
SLUGS = [re.sub(r'[^a-z0-9]+','-',t.lower()).strip('-') for t in TITLES]
EDITION = re.search(r'Edition ([0-9.]+) · (.+)',MD).groups()
IMG = re.compile(r'!\[([^\]]+)\]\(([^)]+)\)')
LINK = re.compile(r'\[([^\]]+)\]\(([^)]+)\)')


def fonts():
    for n,i in [('Body',7),('Medium',5),('Demi',2),('Bold',0),('Italic',4)]:
        pdfmetrics.registerFont(TTFont(n,'/System/Library/Fonts/Avenir Next.ttc',subfontIndex=i))
    pdfmetrics.registerFontFamily('Body',normal='Body',bold='Demi',italic='Italic',boldItalic='Bold')
    pdfmetrics.registerFont(TTFont('Title','/System/Library/Fonts/Supplemental/Georgia.ttf'))


def uri(url):
    if url.startswith('#'):
        if url[1:] not in SLUGS:raise ValueError('Unknown section '+url)
        return url
    if url.startswith('https://'):return url
    if not (ROOT/unquote(url)).is_file():raise FileNotFoundError(url)
    return os.path.relpath(ROOT/url,OUT.parent)


def rich(t):
    def link(m):
        return '<link href='+quoteattr(uri(m[2]))+' color="'+LEAF+'"><u>'+escape(m[1])+'</u></link>'
    chunks=LINK.split(t)
    text=escape(chunks[0])
    for m,tail in zip(LINK.finditer(t),chunks[3::3]):
        text+=link(m)+escape(tail)
    text=re.sub(r'\*\*(.+?)\*\*',r'<b>\1</b>',text)
    return text


def blocks(page):
    for b in re.split(r'\n\s*\n',page.split('\n',1)[1].strip()):
        if b.startswith('|'):
            lines=b.splitlines()
            cells=[[s.strip() for s in x.strip('|').split('|')] for x in [lines[0]]+lines[2:]]
            if any(len(row)!=len(cells[0]) for row in cells):raise ValueError('Malformed table')
            yield ('photos' if IMG.search(b) else 'data'),cells
        elif b.startswith('!['):yield 'figure',IMG.fullmatch(b)[2]
        elif b.startswith('### '):yield 'heading',b[4:]
        elif b.startswith('*') and not b.startswith('**') and b.endswith('*'):yield 'caption',b[1:-1]
        elif b.startswith('- ') or re.match(r'^\d+\. ',b):
            for item in b.splitlines():
                key,val=item.split(' ',1)
                yield 'item',(key.rstrip('.'),val)
        elif b.startswith('**Master product'):yield 'edition',b.replace('**','')
        elif b.startswith('**') and not b.startswith('**B against A**'):yield 'call',b
        elif b.startswith('[') and '](' in b and ' · ' in b:yield 'links',b
        else:yield 'paragraph',b


def small(c,x,y,t,size=9,face='Body',col=MUTED,align='left'):
    c.setFont(face,size)
    c.setFillColor(HexColor(col))
    (c.drawRightString if align=='right' else c.drawString)(x,y,t)


def rule(c,y,x=X,w=WIDTH):
    c.setStrokeColor(HexColor(HAIR))
    c.setLineWidth(.55)
    c.line(x,y,x+w,y)


def fill(c,x,top,w,h,color):
    c.setFillColor(HexColor(color))
    c.rect(x,top-h,w,h,stroke=0,fill=1)


def paragraph(t,width,size,face='Body',color=INK,leading=1.35):
    p=Paragraph(rich(t),ParagraphStyle('reading',fontName=face,fontSize=size,leading=size*leading,
                textColor=HexColor(color),spaceAfter=0,splitLongWords=False))
    p.wrap(width,10000)
    return p


def draw_table(c,n,rows,y,s):
    widths=[WIDTH*r for r in FRACTIONS[n]]
    if len(widths)!=len(rows[0]):raise ValueError('Unexpected column count')
    pad=8.0*s
    for i,row in enumerate(rows):
        size=(10.1 if i==0 else 10.72)*s
        parts=[paragraph(t,w-2*pad,size,'Demi' if not j or i==0 else 'Body',
                         SHEET if i==0 else INK,1.29) for j,(w,t) in enumerate(zip(widths,row))]
        rh=max(p.height for p in parts)+pad*1.82
        if c:
            if i%2==0:fill(c,X,y,WIDTH,rh,INK if i==0 else SAND)
            x=X
            for w,p in zip(widths,parts):
                p.drawOn(c,x+pad,y-pad*.84-p.height)
                x+=w
            if i:rule(c,y-rh)
        y-=rh
    return y


def draw_images(c,rows,y,s):
    count=len(rows[0])
    gap=8
    iw=(WIDTH-(count-1)*gap)/count
    for heading,values in zip(rows[::2],rows[1::2]):
        if c:
            for j,head in enumerate(heading):
                small(c,X+j*(iw+gap),y-10,head.replace('**',''),9.9,'Demi',INK)
        y-=16
        paths=[ROOT/IMG.fullmatch(t)[2] for t in values]
        h=iw*2/3
        if c:
            for j,path in enumerate(paths):
                c.drawImage(str(path),X+j*(iw+gap),y-h,iw,h,preserveAspectRatio=True,anchor='c')
        y-=h+8
    return y+7


def contents(c,n,parts,s):
    y=H-(128 if n==1 else 117)
    for idx,(kind,t) in enumerate(parts):
        if kind=='data':
            y=draw_table(c,n,t,y-2,s)-11*s
            continue
        if kind=='photos':
            y=draw_images(c,t,y-2,s)-6
            continue
        if kind=='figure':
            w,h=ImageReader(str(ROOT/t)).getSize()
            span=WIDTH
            hh=span*h/w
            if c:c.drawImage(str(ROOT/t),X,y-hh,span,hh)
            y-=hh+7
            continue
        size,face,leading,col=11.72*s,'Body',1.37,INK
        x,span,gap,pad=X,WIDTH,10*s,0.
        if kind=='heading':
            size,face,leading,col=14.1*s,'Demi',1.2,LEAF
            gap=7*s
            y-=4*s
        elif kind=='edition':
            size,face,leading,col=11.0,'Demi',1.2,COPPER
            y+=3
            gap=17
        elif kind in ('caption','links'):
            size,face,leading,col=(9.35 if kind=='caption' else 10.1)*s,'Body',1.32,MUTED
            gap=10*s
        elif kind=='item':
            key,t=t
            size=11.44*s
            x+=23
            span-=23
            gap=8*s
            if c:
                if key=='-':fill(c,X+3,y-6*s,5,5,COPPER)
                else:small(c,X,y-size,key.zfill(2),10.4*s,'Demi',COPPER)
        elif kind=='call':
            size,leading=11.34*s,1.35
            x+=12
            span-=24
            pad=9*s
        elif idx==0 or (n==1 and idx==1):
            size,face,leading=(15.4 if n==1 else 13.6)*s,'Title',1.34
            gap=14*s
        p=paragraph(t,span,size,face,col,leading)
        if c:
            if kind=='call':
                fill(c,X,y,WIDTH,p.height+2*pad,SKY)
                fill(c,X,y,2.2,p.height+2*pad,LEAF)
            p.drawOn(c,x,y-p.height-pad)
        y-=p.height+gap+2*pad
    return y+gap


def build():
    fonts()
    if not __debug__:raise RuntimeError('Run without -O to validate the section index')
    assert len(PAGES)==len(AREA) and len(set(SLUGS))==len(SLUGS)
    for path in IMG.finditer(MD):uri(path[2])
    OUT.parent.mkdir(parents=True,exist_ok=True)
    work=ROOT/'tmp/pdfs'
    work.mkdir(parents=True,exist_ok=True)
    target=work/OUT.name
    c=Canvas(str(target),pagesize=(W,H),pageCompression=1)
    c.setTitle('Film Computer | Master product and research strategy')
    c.setSubject('Material science, film rendering and photographic intelligence | Edition '+EDITION[0])
    c.setCreator('Film Computer')
    c.setAuthor('Film Computer')
    c.showOutline()
    for n,page in enumerate(PAGES,1):
        parts=list(blocks(page))
        for percent in range(104,84,-1):
            s=percent/100
            y=contents(None,n,parts,s)
            if y>=63:break
        else:raise ValueError(f'Page {n} too long. Edit the source.')
        title=TITLES[n-1]
        c.bookmarkPage(SLUGS[n-1])
        c.addOutlineEntry(title,SLUGS[n-1])
        fill(c,0,H,W,H,SHEET)
        for j,col in enumerate((LEAF,'#CF9B70',INK)):fill(c,X+7*j,H-31,5,10,col)
        small(c,X+28,H-40,'FILM COMPUTER',9.4,'Bold',INK)
        small(c,RIGHT,H-40,AREA[n-1].upper(),9.45,'Demi',COPPER,'right')
        rule(c,H-54)
        ts=41 if n==1 else 28.2
        ts=min(ts,WIDTH/pdfmetrics.stringWidth(title,'Title',1))
        small(c,X,H-(110 if n==1 else 94),title,ts,'Title',INK)
        y=contents(c,n,parts,s)
        print(f'{n:02d} / {s:.2f} / remaining {y-51:4.0f} pt   {title}')
        rule(c,45)
        small(c,X,26,'PRODUCT AND RESEARCH STRATEGY    /    '+EDITION[0],8.45,'Demi')
        small(c,W*.56,26,EDITION[1],8.6)
        small(c,RIGHT,26,f'{n:02d}    /    {len(PAGES)}',9.4,'Demi',INK,'right')
        c.linkRect('Overview',SLUGS[0],(X,H-49,X+126,H-24),relative=0,thickness=0)
        c.showPage()
    c.save()
    os.replace(target,OUT)


if __name__=='__main__':build()

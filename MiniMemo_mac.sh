#!/bin/bash
# MiniMemo 맥 버전: 이 파일 안의 소스로 앱을 만들어 ~/Applications/MiniMemo.app 에 넣고,
# 나눠 줄 수 있는 ~/Downloads/MiniMemo_mac.zip 도 만듭니다.
# 실행: bash ~/Downloads/MiniMemo_mac.sh      삭제: 만들어진 MiniMemo.app 을 휴지통으로
# 네트워크 접속 없음, 관리자 암호 필요 없음.
set -euo pipefail

if [ "$(uname)" != "Darwin" ]; then echo "맥에서만 실행할 수 있어요."; exit 1; fi
if ! xcode-select -p >/dev/null 2>&1; then
  echo "애플 개발자 도구가 필요해요. 지금 뜨는 창에서 '설치'를 누르고, 끝나면 이 명령을 다시 실행하세요."
  xcode-select --install || true
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
APP="$TMP/MiniMemo.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cat > "$APP/Contents/Info.plist" <<'MINIMEMO_EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>MiniMemo</string>
<key>CFBundleExecutable</key><string>MiniMemo</string>
<key>CFBundleIdentifier</key><string>local.minimemo</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>11.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
MINIMEMO_EOF

cat > "$TMP/main.swift" <<'MINIMEMO_EOF'
import AppKit
import WebKit

final class GameView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler {
    var window: NSWindow!
    var web: GameView!
    var opacity: CGFloat = 0.85
    var autoFade = false
    var timer: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "app")
        let saved = UserDefaults.standard.string(forKey: "state") ?? "{}"
        if let data = try? JSONSerialization.data(withJSONObject: [saved]),
           let literal = String(data: data, encoding: .utf8) {
            config.userContentController.addUserScript(WKUserScript(
                source: "window.__state = \(literal)[0];", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }

        let rect = NSRect(x: 0, y: 0, width: 360, height: 572)
        web = GameView(frame: rect, configuration: config)
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "메모"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 290, height: 400)
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.collectionBehavior = [.fullScreenNone]
        window.contentView = web
        window.delegate = self
        if !window.setFrameUsingName("main"), let area = NSScreen.main?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: area.maxX - window.frame.width - 24, y: area.minY + 24))
        }
        _ = window.setFrameAutosaveName("main")

        if let url = Bundle.main.url(forResource: "index", withExtension: "html"),
           let html = try? String(contentsOf: url, encoding: .utf8) {
            _ = web.loadHTMLString(html, baseURL: nil)
        }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(web)
        NSApp.activate(ignoringOtherApps: true)
        timer = Timer.scheduledTimer(timeInterval: 0.04, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any], let type = m["t"] as? String else { return }
        switch type {
        case "win":
            opacity = CGFloat((m["op"] as? NSNumber)?.doubleValue ?? 85) / 100
            autoFade = (m["fade"] as? NSNumber)?.boolValue ?? false
            let pin = (m["pin"] as? NSNumber)?.boolValue ?? true
            let dark = (m["dark"] as? NSNumber)?.boolValue ?? false
            window.level = pin ? .floating : .normal
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.backgroundColor = dark
                ? NSColor(srgbRed: 31 / 255, green: 33 / 255, blue: 37 / 255, alpha: 1) : NSColor.white
        case "save":
            if let s = m["s"] as? String { UserDefaults.standard.set(s, forKey: "state") }
        case "hide":
            NSApp.hide(nil)
        default:
            break
        }
    }

    // 다른 앱으로 가면 흐려지고, 돌아오거나 마우스를 올리면 원래대로
    @objc func tick() {
        let full = !autoFade || window.isKeyWindow || window.frame.contains(NSEvent.mouseLocation)
        let want: CGFloat = full ? opacity : max(0.1, opacity * 0.4)
        let now = window.alphaValue
        let diff = want - now
        if abs(diff) < 0.004 { return }
        window.alphaValue = abs(diff) < 0.03 ? want : now + diff * 0.4
    }

    func windowDidBecomeKey(_ note: Notification) { web.evaluateJavaScript("window.setActive && setActive(true)", completionHandler: nil) }
    func windowDidResignKey(_ note: Notification) { web.evaluateJavaScript("window.setActive && setActive(false)", completionHandler: nil) }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { return true }

    func buildMenu() {
        let bar = NSMenu()
        let item = NSMenuItem()
        let menu = NSMenu()
        menu.addItem(withTitle: "가리기", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        menu.addItem(withTitle: "최소화", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: "창 닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = menu
        bar.addItem(item)
        NSApp.mainMenu = bar
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
MINIMEMO_EOF

cat > "$APP/Contents/Resources/index.html" <<'MINIMEMO_EOF'
<!DOCTYPE html><html lang="ko"><head><meta charset="utf-8"><title>메모</title>
<style>html,body{margin:0;height:100%;overflow:hidden;background:#fff}canvas{display:block;width:100vw;height:100vh;touch-action:none;-webkit-user-select:none;user-select:none;cursor:default}</style>
</head><body><canvas id="c"></canvas><script>
"use strict";
const cv=document.getElementById('c'),g=cv.getContext('2d');
const native=m=>{try{webkit.messageHandlers.app.postMessage(m)}catch(e){}};
let S={};try{S=JSON.parse(window.__state||'{}')||{}}catch(e){}
const LIGHT={bg:'#ffffff',panel:'#f1f2f4',cell:'#e3e5e9',text:'#33373d',dim:'#777d87',line:'#d5d8dd',accent:'#66788f',warn:'#b0605c',
 tiles:['#ffffff','#edf0f4','#dce3eb','#c8d3df','#b1c0d0','#98abc0','#7f95ae','#687f9a','#536a85','#40556f','#2e4159']};
const DARK={bg:'#1f2125',panel:'#292c31',cell:'#363a41',text:'#d6d9de',dim:'#949aa4',line:'#3d4148',accent:'#8095ae',warn:'#d08580',
 tiles:['#41464e','#49515c','#505d6c','#586a7e','#617890','#6c87a3','#7c98b4','#90aac4','#a7bed4','#c0d2e3','#dce8f2']};
let T=LIGHT;
const on=c=>{const n=parseInt(c.slice(1),16);return (n>>16)*.3+(n>>8&255)*.59+(n&255)*.11>138?'#2b2f35':'#ffffff'};
const rnd=n=>Math.floor(Math.random()*n);
const ints=(a,n,lo,hi)=>Array.isArray(a)&&a.length===n&&a.every(x=>Number.isInteger(x)&&x>=lo&&x<=hi);
const num=(x,d)=>Number.isFinite(x)?x:d;
function box(x,y,w,h,r,c,a){if(w<=0||h<=0)return;r=Math.min(r,w/2,h/2);g.globalAlpha=a===undefined?1:a;g.fillStyle=c;g.beginPath();
 g.moveTo(x+r,y);g.arcTo(x+w,y,x+w,y+h,r);g.arcTo(x+w,y+h,x,y+h,r);g.arcTo(x,y+h,x,y,r);g.arcTo(x,y,x+w,y,r);g.fill();g.globalAlpha=1}
function str(s,x,y,px,bold,c,al){g.font=(bold?'600 ':'400 ')+px+'px -apple-system,"Apple SD Gothic Neo","Noto Sans CJK KR",sans-serif';g.fillStyle=c;g.textAlign=al||'center';g.textBaseline='middle';g.fillText(s,x,y+px*.04)}
function overlay(x,y,s,a,b){box(x,y,s,s,6,T.bg,.85);str(a,x+s/2,y+s/2-14,18,true,T.text);str(b,x+s/2,y+s/2+14,12,false,T.dim)}

const G2048={name:'2048',b:null,prev:null,score:0,best:0,ps:0,over:false,anim:null,t:0,merged:[],spawn:-1,from:null,
 load(s){s=s||{};this.best=num(s.best,0);if(ints(s.b,16,0,17)&&s.b.some(x=>x)){this.b=s.b;this.score=num(s.score,0);this.over=!this.can()}else this.fresh()},
 save(){return{best:this.best,score:this.score,b:this.b}},
 status(){return'점수 '+this.score+'   최고 '+this.best},
 extra(){return this.prev?'되돌리기':null},
 extraClick(){if(!this.prev)return;this.b=this.prev;this.score=this.ps;this.prev=null;this.over=false;this.anim=null},
 fresh(){this.b=Array(16).fill(0);this.score=0;this.over=false;this.prev=null;this.anim=null;this.add();this.add()},
 add(){const e=[];this.b.forEach((v,i)=>{if(!v)e.push(i)});if(!e.length)return;this.spawn=e[rnd(e.length)];this.b[this.spawn]=rnd(10)?1:2},
 can(){const b=this.b;return b.some((v,i)=>!v||(i%4<3&&v===b[i+1])||(i<12&&v===b[i+4]))},
 key(k){const d={ArrowLeft:[0,1,4],KeyA:[0,1,4],ArrowRight:[3,-1,4],KeyD:[3,-1,4],ArrowUp:[0,4,1],KeyW:[0,4,1],ArrowDown:[12,-4,1],KeyS:[12,-4,1]}[k];
  if(!d||this.over)return;const[st,step,line]=d,n=Array(16).fill(0),mv=[],mg=[];let gain=0,moved=false;
  for(let l=0;l<4;l++){let put=0,can=false;const o=st+l*line;for(let i=0;i<4;i++){const at=o+i*step,v=this.b[at];if(!v)continue;const la=o+(put-1)*step;let to;
   if(can&&n[la]===v){n[la]++;gain+=1<<n[la];mg.push(la);to=la;can=false}else{to=o+put*step;n[to]=v;put++;can=true}
   if(to!==at)moved=true;mv.push([at,to,v])}}
  if(!moved)return;this.prev=this.b;this.ps=this.score;this.b=n;this.score+=gain;this.best=Math.max(this.best,this.score);this.anim=mv;this.merged=mg;this.t=0;this.add();this.over=!this.can()},
 down(x,y){if(this.over){this.fresh();return}this.from=[x,y]},move(){},
 up(x,y){if(!this.from)return;const dx=x-this.from[0],dy=y-this.from[1];this.from=null;if(Math.max(Math.abs(dx),Math.abs(dy))<20)return;
  this.key(Math.abs(dx)>Math.abs(dy)?(dx>0?'ArrowRight':'ArrowLeft'):(dy>0?'ArrowDown':'ArrowUp'))},
 tick(ms){if(!this.anim)return false;this.t+=ms;if(this.t>=180){this.anim=null;this.merged=[];this.spawn=-1}return true},
 draw(A){const s=Math.min(A.w,A.h-28),gap=s*.022,c=(s-gap*5)/4,X=A.x+(A.w-s)/2,Y=A.y,at=i=>[X+gap+i%4*(c+gap),Y+gap+(i>>2)*(c+gap)];
  box(X,Y,s,s,8,T.panel);for(let i=0;i<16;i++){const p=at(i);box(p[0],p[1],c,c,5,T.cell)}
  const tile=(x,y,z,v)=>{const col=T.tiles[Math.min(v,11)-1],t=String(1<<v);box(x,y,z,z,5,col);str(t,x+z/2,y+z/2,z*[0,.36,.36,.32,.26,.21,.18][t.length],true,on(col))};
  if(this.anim&&this.t<90){const k=1-Math.pow(1-this.t/90,2);for(const[f,t,v]of this.anim){const a=at(f),z=at(t);tile(a[0]+(z[0]-a[0])*k,a[1]+(z[1]-a[1])*k,c,v)}}
  else this.b.forEach((v,i)=>{if(!v)return;let[x,y]=at(i),q=0;if(this.anim){const k=Math.min(1,(this.t-90)/90);if(i===this.spawn)q=-c*.3*(1-k);else if(this.merged.includes(i))q=Math.sin(k*Math.PI)*c*.04}tile(x-q,y-q,c+2*q,v)});
  if(this.over&&!this.anim)overlay(X,Y,s,'더 움직일 곳이 없어요','클릭하면 새로 시작');
  str('방향키 또는 드래그',A.x+A.w/2,Y+s+18,11,false,T.dim)}};

const LV=[[8,10,10,'쉬움'],[10,13,20,'보통'],[12,16,36,'어려움']];
const MINES={name:'지뢰찾기',lv:0,bests:[0,0,0],
 load(s){s=s||{};this.lv=[0,1,2].includes(s.lv)?s.lv:0;if(ints(s.bests,3,0,1e7))this.bests=s.bests;this.fresh()},
 save(){return{lv:this.lv,bests:this.bests}},
 status(){const b=this.bests[this.lv];return'남음 '+(this.n-this.flags)+'   '+Math.floor(this.ms/1000)+'초'+(b?'   최고 '+b+'초':'')},
 extra(){return LV[this.lv][3]},extraClick(){this.lv=(this.lv+1)%3;this.fresh()},key(){},move(){},up(){},
 fresh(){[this.w,this.h,this.n]=LV[this.lv];const z=()=>Array(this.w*this.h).fill(false);this.mine=z();this.op=z();this.fl=z();this.flags=this.open=this.ms=0;this.started=this.dead=this.win=false;this.boom=-1},
 near(i){const r=[],x=i%this.w,y=Math.floor(i/this.w);for(let b=-1;b<2;b++)for(let a=-1;a<2;a++){const p=x+a,q=y+b;if((a||b)&&p>=0&&q>=0&&p<this.w&&q<this.h)r.push(q*this.w+p)}return r},
 count(i,f){return this.near(i).filter(j=>f[j]).length},
 plant(f){const safe=this.near(f).concat(f);for(let k=0;k<this.n;){const i=rnd(this.w*this.h);if(this.mine[i]||safe.includes(i))continue;this.mine[i]=true;k++}this.started=true},
 openAt(i){const st=[i];while(st.length){i=st.pop();if(this.op[i]||this.fl[i])continue;if(this.mine[i]){this.dead=true;this.boom=i;return}this.op[i]=true;this.open++;if(!this.count(i,this.mine))st.push(...this.near(i))}
  if(this.open===this.w*this.h-this.n){this.win=true;const s=Math.max(1,Math.floor(this.ms/1000)),b=this.bests[this.lv];if(!b||s<b)this.bests[this.lv]=s}},
 down(x,y,right){if(this.dead||this.win){this.fresh();return}x=Math.floor((x-this.ox)/this.cs);y=Math.floor((y-this.oy)/this.cs);if(x<0||y<0||x>=this.w||y>=this.h)return;const i=y*this.w+x;
  if(right){if(!this.op[i]){this.fl[i]=!this.fl[i];this.flags+=this.fl[i]?1:-1}return}
  if(this.fl[i])return;if(!this.started)this.plant(i);
  if(this.op[i]){if(this.count(i,this.mine)===this.count(i,this.fl))for(const j of this.near(i)){if(!this.op[j]&&!this.fl[j])this.openAt(j);if(this.dead||this.win)break}}else this.openAt(i)},
 tick(d,active){if(!this.started||this.dead||this.win||!active)return false;const a=Math.floor(this.ms/1000);this.ms+=d;return Math.floor(this.ms/1000)!==a},
 draw(A){const w=this.w,h=this.h,cs=this.cs=Math.min(A.w/w,(A.h-26)/h);this.ox=A.x+(A.w-cs*w)/2;this.oy=A.y;const gp=Math.max(.75,cs*.04);
  for(let i=0;i<w*h;i++){const x=this.ox+i%w*cs+gp,y=this.oy+Math.floor(i/w)*cs+gp,z=cs-2*gp;box(x,y,z,z,3,i===this.boom?T.warn:this.op[i]?T.panel:T.cell);
   if(this.op[i]){const c=this.count(i,this.mine);if(c)str(c,x+z/2,y+z/2,cs*.5,true,[0,T.dim,T.accent,T.text][c]||T.warn)}
   else if(this.fl[i]){g.fillStyle=this.dead&&!this.mine[i]?T.dim:T.warn;g.beginPath();g.moveTo(x+z*.34,y+z*.24);g.lineTo(x+z*.74,y+z*.42);g.lineTo(x+z*.34,y+z*.6);g.fill();g.strokeStyle=T.text;g.lineWidth=Math.max(1,cs*.06);g.beginPath();g.moveTo(x+z*.34,y+z*.22);g.lineTo(x+z*.34,y+z*.8);g.stroke()}
   else if(this.mine[i]&&this.dead){g.fillStyle=i===this.boom?'#fff':T.text;g.beginPath();g.arc(x+z/2,y+z/2,z*.2,0,7);g.fill()}}
  const end=this.win||this.dead;str(this.win?'성공! '+Math.max(1,Math.floor(this.ms/1000))+'초 · 클릭하면 새로 시작':this.dead?'지뢰를 밟았어요 · 클릭하면 새로 시작':'클릭 열기 · 두 손가락 클릭 깃발 · 숫자 클릭 주변 열기',A.x+A.w/2,this.oy+cs*h+14,11,end,end?T.text:T.dim)}};

const SH=('# ## #/# ### #/#/# #### #/#/#/# ##### #/#/#/#/# ##/## ###/### ##/##/## ###/###/### #./## .#/## ##/#. ##/.# #../#../### ..#/..#/### ###/#../#.. ###/..#/..# '+
 '#./#./## .#/.#/## ##/#./#. ##/.#/.# ###/#.. ###/..# #../### ..#/### ###/.#. .#./### #./##/#. .#/##/.# ##./.## .##/##. #./##/.# .#/##/#.').split(' ').map(s=>{const r=s.split('/'),c=[];r.forEach((l,y)=>[...l].forEach((q,x)=>{if(q==='#')c.push([x,y])}));return{c,w:r[0].length,h:r.length}});
const BLOCKS={name:'블록',best:0,score:0,combo:0,drag:-1,flash:[],fms:0,over:false,
 load(s){s=s||{};this.best=num(s.best,0);if(ints(s.b,64,0,1)&&ints(s.hand,3,-1,SH.length-1)&&s.hand.some(x=>x>=0)){this.b=s.b;this.hand=s.hand;this.score=num(s.score,0);this.combo=num(s.combo,0);this.over=!this.any()}else this.fresh()},
 save(){return{best:this.best,score:this.score,combo:this.combo,b:this.b,hand:this.hand}},
 status(){return'점수 '+this.score+'   최고 '+this.best+(this.combo>1?'   연속 '+this.combo:'')},extra(){return null},extraClick(){},key(){},
 fresh(){this.b=Array(64).fill(0);this.score=this.combo=0;this.over=false;this.drag=-1;this.flash=[];this.deal()},
 deal(){for(let t=0;t<60;t++){this.hand=[0,0,0].map(()=>rnd(SH.length));if(this.any())return}this.hand[0]=0},
 fits(s,x,y){return s.c.every(([a,b])=>{a+=x;b+=y;return a>=0&&b>=0&&a<8&&b<8&&!this.b[b*8+a]})},
 fitsAny(k){for(let i=0;i<64;i++)if(this.fits(SH[k],i%8,i>>3))return true;return false},
 any(){return this.hand.some(k=>k>=0&&this.fitsAny(k))},
 target(s){return[Math.round((this.at[0]-this.X)/this.cs-s.w/2),Math.round((this.at[1]-this.Y)/this.cs-s.h/2)]},
 down(x,y,right){if(right)return;if(this.over){this.fresh();return}if(y<this.Y+this.s)return;const i=Math.floor((x-this.X)/(this.s/3));if(i>=0&&i<3&&this.hand[i]>=0){this.drag=i;this.at=[x,y]}},
 move(x,y){if(this.drag>=0)this.at=[x,y]},
 up(x,y){if(this.drag<0)return;this.at=[x,y];const s=SH[this.hand[this.drag]],[ox,oy]=this.target(s);
  if(this.fits(s,ox,oy)){for(const[a,b]of s.c)this.b[(oy+b)*8+ox+a]=1;this.score+=s.c.length;this.hand[this.drag]=-1;this.clear();if(this.hand.every(k=>k<0))this.deal();this.best=Math.max(this.best,this.score);this.over=!this.any()}this.drag=-1},
 clear(){const hit=new Set();let n=0;for(let i=0;i<8;i++){const r=[],c=[];for(let j=0;j<8;j++){r.push(i*8+j);c.push(j*8+i)}for(const l of[r,c])if(l.every(k=>this.b[k])){n++;l.forEach(k=>hit.add(k))}}
  if(!n){this.combo=0;return}hit.forEach(k=>this.b[k]=0);this.combo++;this.score+=10*n*n+5*(this.combo-1)*n;this.flash=[...hit];this.fms=220},
 tick(ms){if(!this.flash.length)return false;this.fms-=ms;if(this.fms<=0)this.flash=[];return true},
 draw(A){const s=this.s=Math.min(A.w,A.h-96),X=this.X=A.x+(A.w-s)/2,Y=this.Y=A.y,cs=this.cs=s/8,th=Math.min(A.y+A.h-Y-s,130),ts=Math.min(s/3,th)/5.4;
  const cell=(x,y,z,c,a)=>{const q=Math.max(.5,z*.04);box(x+q,y+q,z-2*q,z-2*q,z*.12,c,a)},piece=(p,x,y,z,c,a)=>p.c.forEach(([u,v])=>cell(x+u*z,y+v*z,z,c,a));
  for(let i=0;i<64;i++)cell(X+i%8*cs,Y+(i>>3)*cs,cs,this.b[i]?T.accent:T.panel);
  for(const i of this.flash)cell(X+i%8*cs,Y+(i>>3)*cs,cs,T.accent,Math.max(0,this.fms/220));
  this.hand.forEach((k,i)=>{if(k<0||i===this.drag)return;const p=SH[k];piece(p,X+s/3*(i+.5)-p.w*ts/2,Y+s+th/2-p.h*ts/2,ts,this.fitsAny(k)?T.accent:T.line)});
  if(this.drag>=0){const p=SH[this.hand[this.drag]],[a,b]=this.target(p);if(this.fits(p,a,b))piece(p,X+a*cs,Y+b*cs,cs,T.accent,.35);piece(p,this.at[0]-p.w*cs/2,this.at[1]-p.h*cs/2,cs,T.accent,.78)}
  if(this.over)overlay(X,Y,s,'놓을 자리가 없어요','클릭하면 새로 시작')}};

const games=[G2048,MINES,BLOCKS];['g','m','k'].forEach((k,i)=>games[i].load(S[k]));
let cur=[0,1,2].includes(S.tab)?S.tab:0,op=Math.max(15,Math.min(100,num(S.op,85))),pin=S.pin!==false,fade=!!S.fade,dark=!!S.dark,active=true,hot=null,slide=false,dirty=true,R={};
const sync=()=>{T=dark?DARK:LIGHT;document.body.style.background=T.bg;native({t:'win',op,pin,fade,dark});dirty=true};
const save=()=>native({t:'save',s:JSON.stringify({g:G2048.save(),m:MINES.save(),k:BLOCKS.save(),tab:cur,op,pin,fade,dark})});
window.setActive=a=>{active=a};
function layout(){const w=innerWidth,h=innerHeight,m=12,tw=(w-2*m-60)/3,by=h-36;R={theme:[w-m-56,3,28,26],pin:[w-m-28,3,28,26]};
 for(let i=0;i<3;i++)R['tab'+i]=[m+i*tw,2,tw,30];R.fresh=[w-m-40,39,40,24];if(games[cur].extra())R.extra=[w-m-100,39,56,24];
 R.fade=[w-m-66,by+5,66,24];R.slide=[m+52,by+5,Math.max(40,w-2*m-66-98),24];return{x:m,y:69,w:w-2*m,h:by-71}}
function draw(){const w=innerWidth,h=innerHeight,d=devicePixelRatio||1;if(cv.width!==Math.round(w*d)||cv.height!==Math.round(h*d)){cv.width=Math.round(w*d);cv.height=Math.round(h*d)}
 g.setTransform(d,0,0,d,0,0);g.fillStyle=T.bg;g.fillRect(0,0,w,h);const A=layout(),G=games[cur],m=12;
 const btn=(k,s,o)=>{const r=R[k],c=o?T.accent:hot===k?T.cell:T.panel;box(...r,4,c);str(s,r[0]+r[2]/2,r[1]+12,11,false,o?on(c):T.text)};
 for(const k of['theme','pin'])if(hot===k)box(...R[k],4,T.cell);
 g.strokeStyle=g.fillStyle=T.dim;g.lineWidth=1.3;let x=R.theme[0]+14,y=R.theme[1]+13;g.beginPath();g.arc(x,y,5,0,7);g.stroke();g.beginPath();g.arc(x,y,5,Math.PI/2,Math.PI*1.5);g.fill();
 x=R.pin[0]+14;if(pin)g.fillRect(x-4,y-6,8,7);else g.strokeRect(x-3.5,y-6,7,7);g.beginPath();g.moveTo(x-6,y+1);g.lineTo(x+6,y+1);g.moveTo(x,y+1);g.lineTo(x,y+7);g.stroke();
 g.fillStyle=T.line;g.fillRect(m,32,w-2*m,1);
 games.forEach((q,i)=>{const r=R['tab'+i];str(q.name,r[0]+r[2]/2,r[1]+15,12,i===cur,i===cur?T.text:T.dim);if(i===cur){g.fillStyle=T.accent;g.fillRect(r[0],31,r[2],2)}});
 str(G.status(),m,51,12,false,T.text,'left');btn('fresh','새로');if(R.extra)btn('extra',G.extra());
 const s=R.slide,sy=s[1]+12,kx=s[0]+6+(s[2]-12)*(op-15)/85;str('불투명도',m,sy,11,false,T.dim,'left');box(s[0],sy-1.5,s[2],3,1.5,T.cell);box(s[0],sy-1.5,kx-s[0],3,1.5,T.accent);g.fillStyle=T.accent;g.beginPath();g.arc(kx,sy,6,0,7);g.fill();
 str(op+'%',s[0]+s[2]+23,sy,11,false,T.dim);btn('fade','자동 흐림',fade);G.draw(A)}
const hit=(x,y)=>Object.keys(R).find(k=>{const r=R[k];return x>=r[0]&&y>=r[1]&&x<r[0]+r[2]&&y<r[1]+r[3]})||null;
const setOp=v=>{op=Math.max(15,Math.min(100,Math.round(v)));sync()},slideTo=x=>setOp(15+(x-R.slide[0]-6)/(R.slide[2]-12)*85);
cv.addEventListener('pointerdown',e=>{e.preventDefault();if(dirty){dirty=false;draw()}if(e.button>0&&e.button!==2)return;const x=e.clientX,y=e.clientY,right=e.button===2||e.ctrlKey,k=hit(x,y);try{cv.setPointerCapture(e.pointerId)}catch(_){}
 if(!k){if(y>66&&y<innerHeight-36)games[cur].down(x,y,right)}
 else if(!right){if(k.startsWith('tab'))cur=+k[3];else if(k==='pin')pin=!pin;else if(k==='theme')dark=!dark;else if(k==='fade')fade=!fade;else if(k==='fresh')games[cur].fresh();else if(k==='extra')games[cur].extraClick();else{slide=true;slideTo(x)}sync()}
 dirty=true;save()});
cv.addEventListener('pointermove',e=>{if(slide){slideTo(e.clientX);return}const k=hit(e.clientX,e.clientY);if(k!==hot){hot=k;dirty=true}if(e.buttons&1){games[cur].move(e.clientX,e.clientY);dirty=true}});
cv.addEventListener('pointerup',e=>{if(slide)slide=false;else if(e.button===0)games[cur].up(e.clientX,e.clientY);dirty=true;save()});
cv.addEventListener('pointerleave',()=>{hot=null;dirty=true});
addEventListener('contextmenu',e=>e.preventDefault());
let acc=0,wt=0;addEventListener('wheel',e=>{e.preventDefault();acc+=e.deltaY;if(Math.abs(acc)>=12){setOp(op-Math.sign(acc)*2);acc=0;clearTimeout(wt);wt=setTimeout(save,300)}},{passive:false});
addEventListener('keydown',e=>{const k=e.code;if(e.metaKey||e.ctrlKey){if(k==='KeyZ'){e.preventDefault();if(cur===0)G2048.extraClick();dirty=true;save()}return}
 e.preventDefault();if(k==='Escape'){native({t:'hide'});return}
 if(/^Digit[123]$/.test(k))cur=+k[5]-1;else games[cur].key(k);dirty=true;save()});
addEventListener('resize',()=>{dirty=true;draw()});
let last=performance.now();function loop(n){const d=Math.max(0,Math.min(100,n-last));last=n;if(games[cur].tick(d,active))dirty=true;if(dirty){dirty=false;draw()}requestAnimationFrame(loop)}
sync();draw();requestAnimationFrame(loop);
</script></body></html>
MINIMEMO_EOF

echo "만드는 중... (1분 안팎)"
# 애플 실리콘과 인텔 맥 양쪽에서 도는 앱으로 합침 (macOS 11 이상)
for ARCH in arm64 x86_64; do
  xcrun swiftc -O -target "$ARCH-apple-macos11.0" "$TMP/main.swift" -o "$TMP/MiniMemo-$ARCH"
done
xcrun lipo -create "$TMP/MiniMemo-arm64" "$TMP/MiniMemo-x86_64" -output "$APP/Contents/MacOS/MiniMemo"
codesign --force --sign - "$APP"

ZIP="$HOME/Downloads/MiniMemo_mac.zip"
mkdir -p "$HOME/Downloads"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

DEST="$HOME/Applications"
mkdir -p "$DEST"
rm -rf "$DEST/MiniMemo.app"
mv "$APP" "$DEST/"
echo "완료: $DEST/MiniMemo.app"
echo "나눠 줄 파일: $ZIP"
open "$DEST/MiniMemo.app" || true

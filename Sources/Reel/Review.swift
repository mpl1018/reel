import Foundation

enum Review {
  static func write(movie: Movie, notes: [Note], to target: URL) async throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".mp4")
    defer { try? FileManager.default.removeItem(at: temp) }
    try await movie.export(to: temp, small: true)
    let data = try Data(contentsOf: temp, options: .mappedIfSafe)
    guard data.count < 90_000_000 else {
      throw Problem("This review exceeds 90 MB. Trim the video or export an MP4.")
    }
    let json = String(decoding: try JSONEncoder().encode(notes), as: UTF8.self)
      .replacingOccurrences(of: "<", with: "\\u003c")
    let page = """
      <!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
      <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; media-src data:">
      <title>Reel · Review</title>
      <style>
      *{box-sizing:border-box}body{margin:0;color:#f5f5f5;background:#141416;font:15px/1.45 system-ui}
      header{padding:18px 4vw;border-bottom:1px solid #ffffff17;font-weight:600}small{color:#aaa;font:12px monospace}
      main{display:grid;grid-template-columns: minmax(0,1fr) 300px;gap:32px;padding:4vw;align-items:start}
      #stage{position:relative;max-width:100%;margin:auto}video{display:block;width:100%;border-radius:8px}#marks{position:absolute;inset:0;pointer-events:none}
      #marks div{position:absolute;outline:2px solid #ff6549;border-radius:4px}b{background:#ff6549;padding:2px 6px;border-radius:6px;color:white;font-size:12px}
      button{display:block;cursor:pointer;color:inherit;width:100%;font:inherit;text-align:left;background:none;border:none;padding:14px;border-bottom:1px solid #ffffff18;overflow-wrap:anywhere}
      button:hover,button.active{background:#ffffff0e}p{margin:10px 0 0;white-space:pre-wrap}aside{max-height:80vh;overflow:auto}
      @media(max-width:850px){main{display:block}aside{margin-top:22px}}
      </style><header>Reel　 <small>Review</small></header><main><section><div id="stage"><video id="v" controls playsinline src="data:video/mp4;base64,\(data.base64EncodedString())"></video><div id="marks"></div></div></section><aside></aside></main>
      <script>
      const notes=\(json),video=document.querySelector('video'),list=document.querySelector('aside'),layer=document.querySelector('#marks');
      function draw(){
        layer.replaceChildren()
        notes.forEach((n,i)=>{
          const active=n.end!=null ? video.currentTime>=n.at && video.currentTime<n.end : Math.abs(video.currentTime-n.at)<\(0.52/movie.fps)
          list.children[i].classList.toggle('active',active)
          if(!active||!n.rect)return
          const [[x,y],[w,h]]=n.rect, el=document.createElement('div'), label=document.createElement('b')
          Object.assign(el.style,{left:x*100+'%',top:y*100+'%',width:w*100+'%',height:h*100+'%'})
          label.textContent=i+1;el.append(label);layer.append(el)
        })
      }
      notes.forEach((n,i)=>{
        const btn=document.createElement('button'),heading=document.createElement('small'),body=document.createElement('p')
        const stamp=t=>Math.floor(t/60)+':'+(t%60).toFixed(2).padStart(5,'0')
        heading.textContent=(i+1)+'   /   '+stamp(n.at)+(n.end!=null?' – '+stamp(n.end):'')
        body.textContent=n.text;btn.append(heading,body);list.append(btn)
        btn.onclick=()=>{video.pause();video.currentTime=n.at;draw()}
      })
      video.onloadedmetadata=()=>{document.querySelector('#stage').style.maxWidth=(video.videoWidth/video.videoHeight*74)+'vh';list.firstChild?.click()}
      video.ontimeupdate=draw;video.onseeked=draw;if(video.readyState)video.onloadedmetadata()
      </script></html>
      """
    try Task.checkCancellation()
    try Data(page.utf8).write(to: target, options: .atomic)
  }
}

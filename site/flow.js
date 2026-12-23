// The living background: white and light blue drifting into each other, leaning gently towards the pointer.
// One small canvas behind the whole page, drawn at low resolution so it costs almost nothing.
// Without it (no WebGL), the page keeps a plain white and blue gradient.
{
const c = document.getElementById("flow"), gl = c.getContext("webgl", { antialias: false, alpha: false, powerPreference: "low-power" });
const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
if (!gl) c.remove(); else {
  const vs = "attribute vec2 p;void main(){gl_Position=vec4(p,0.,1.);}";
  const fs = `precision mediump float;uniform vec2 r,m;uniform float t,y;
  float h(vec2 p){p=fract(p*vec2(123.34,345.45));p+=dot(p,p+34.345);return fract(p.x*p.y);}
  float n(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*f*(f*(f*6.-15.)+10.);return mix(mix(h(i),h(i+vec2(1,0)),f.x),mix(h(i+vec2(0,1)),h(i+vec2(1,1)),f.x),f.y);}
  void main(){
    vec2 u=gl_FragCoord.xy/r,p=vec2(u.x*r.x/r.y,u.y)*1.15;p.y+=y;p+=(m-.5)*.16;
    vec2 q=vec2(n(p*1.1+t*.11),n(p*1.1+vec2(5.2,1.3)-t*.09));
    float a=n(p*1.25+q*2.1+vec2(t*.07,-t*.05)),b=n(p*.9-q*1.6+vec2(-t*.06,t*.08)+9.);
    vec3 k=mix(vec3(.965,.985,1.),vec3(.70,.865,1.),smoothstep(.25,.78,a));
    k=mix(k,vec3(.47,.76,1.),smoothstep(.45,.92,b)*.8);
    k=mix(k,vec3(1.),smoothstep(.52,.86,q.x*.6+(1.-a)*.55)*.85);
    gl_FragColor=vec4(k+(h(gl_FragCoord.xy+t)-.5)*.012,1.);}`;
  const make = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); return s; };
  const pr = gl.createProgram();
  gl.attachShader(pr, make(gl.VERTEX_SHADER, vs)); gl.attachShader(pr, make(gl.FRAGMENT_SHADER, fs)); gl.linkProgram(pr);
  if (!gl.getProgramParameter(pr, gl.LINK_STATUS)) { console.error(gl.getProgramInfoLog(pr)); c.remove(); } else {
    gl.useProgram(pr);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0); gl.bindAttribLocation(pr, 0, "p"); gl.vertexAttribPointer(gl.getAttribLocation(pr, "p"), 2, gl.FLOAT, false, 0, 0);
    const at = (n) => gl.getUniformLocation(pr, n), R = at("r"), M = at("m"), T = at("t"), Y = at("y");
    let mx = .5, my = .5, x = .5, z = .5, last = 0;
    const size = () => { c.width = Math.ceil(innerWidth / 3); c.height = Math.ceil(innerHeight / 3); gl.viewport(0, 0, c.width, c.height); };
    const paint = (now) => { x += (mx - x) * .04; z += (my - z) * .04; gl.uniform2f(R, c.width, c.height); gl.uniform2f(M, x, z); gl.uniform1f(T, 20 + now / 1000); gl.uniform1f(Y, -scrollY / 2600); gl.drawArrays(gl.TRIANGLES, 0, 3); };
    // Only the sections that let it show through keep it running.
    const showing = new Set(), eye = new IntersectionObserver((es) => es.forEach((e) => e.isIntersecting ? showing.add(e.target) : showing.delete(e.target)));
    document.querySelectorAll(".hero, .how-it, .duel-in, .land").forEach((el) => eye.observe(el));
    const loop = (now) => { if (showing.size && !document.hidden && now - last > 30) { last = now; paint(now); } requestAnimationFrame(loop); };
    size(); paint(0);
    addEventListener("resize", () => { size(); paint(last); });
    if (!calm) { addEventListener("pointermove", (e) => { mx = e.clientX / innerWidth; my = 1 - e.clientY / innerHeight; }, { passive: true }); requestAnimationFrame(loop); }
  }
}
}

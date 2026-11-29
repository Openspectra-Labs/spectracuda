#!/usr/bin/env python3
"""Reproduce source inventory, documentation appendices and native SVG diagrams.
Run from any directory. No RTL is modified. This is a scoped source parser,
not an HDL elaborator; active generate branches are explicitly reviewed below.
"""
from pathlib import Path
import re, math, json, hashlib, subprocess, shutil, html
OUT=Path(__file__).resolve().parent
ROOT=OUT.parents[2]
FPGA=ROOT/'fpga'
def clean(s):
    s=re.sub(r'/\*.*?\*/',lambda m:''.join('\n' if c=='\n' else ' ' for c in m[0]),s,flags=re.S)
    return re.sub(r'//[^\n]*',lambda m:' '*len(m[0]),s)
def balanced(s,i):
    assert s[i]=='('
    d=1;j=i+1
    while d:
        if s[j]=='(':d+=1
        if s[j]==')':d-=1
        j+=1
    return s[i+1:j-1],j
macros={}
for p in (FPGA/'rtl/generated').glob('*.vh'):
    macros.update(dict(re.findall(r'^`define[ \t]+(\w+)[ \t]+([^\n]+)',clean(p.read_text()),re.M)))
def ev(s,env):
    s=s.strip()
    if s.startswith('"'):return s
    s=re.sub(r'`(\w+)',lambda m:'('+str(ev(macros[m[1]],env))+')',s)
    s=re.sub(r"(\d+)'s?([dhbo])([0-9a-fA-F_]+)",lambda m:str(int(m[3].replace('_',''),{'d':10,'h':16,'b':2,'o':8}[m[2]])),s)
    s=re.sub(r"\b\d+'\(([^()]*)\)",r'(\1)',s)
    s=s.replace('$clog2','clog2')
    if '?' in s:
        a,b=s.split('?',1);b,c=b.split(':',1);return ev(b if ev(a,env) else c,env)
    return eval(s,{'__builtins__':{},'clog2':lambda n:math.ceil(math.log2(n))},env)
mods={}
for p in sorted((FPGA/'rtl').rglob('*.v')):
    raw=p.read_text();s=clean(raw);m=re.search(r'\bmodule\s+(\w+)\s*',s);name=m[1];i=m.end();params={}
    if s[i]=='#':
        i=s.index('(',i);part,i=balanced(s,i)
        for q in re.finditer(r'\bparameter\s+(?:(?:integer|signed)\s+)?(\w+)\s*=\s*([^,]+)',part):params[q[1]]=q[2].strip()
    i=s.index('(',i);ports,end=balanced(s,i)
    plist=[];direction=None;width=None;signed=False
    for piece in ports.split(','):
        piece=piece.strip()
        m=re.match(r'(input|output|inout)\s+(.*)',piece,re.S)
        if m:
            direction=m[1];piece=m[2];signed=bool(re.search(r'\bsigned\b',piece));width=re.search(r'\[([^]]+)\]',piece)
            width=width[1] if width else None
            piece=re.sub(r'\b(wire|reg|signed)\b|\[[^]]+\]',' ',piece).strip()
        if piece:plist.append(dict(name=piece,direction=direction,range=width,signed=signed))
    mods[name]=dict(file=p,raw=raw,s=s,params=params,ports=plist,body=end,line=s[:m.start()].count('\n')+1 if False else s[:s.index('module')].count('\n')+1)
# Xilinx leaves: port widths verified from generated core stubs / mappings.
for name in ['xfft_256','tx_xfft_256']:
    p=FPGA/f'build/ip/{name}/{name}_stub.v'
    mods[name]=dict(file=p,raw=p.read_text(),s=clean(p.read_text()),params={},ports=[],body=0,line=1)
def instances(mod):
    s=mods[mod]['s'];result=[]
    for typ in mods:
        for m in re.finditer(r'\b'+re.escape(typ)+r'\s*(#\s*)?',s[mods[mod]['body']:]):
            pos=mods[mod]['body']+m.start();i=mods[mod]['body']+m.end();par={}
            if m[1]:
                i=s.index('(',i);b,i=balanced(s,i)
                for q in re.finditer(r'\.(\w+)\s*\(',b):v,_=balanced(b,b.index('(',q.start()));par[q[1]]=v.strip()
            q=re.match(r'\s*(\w+)\s*\(',s[i:])
            if not q:continue
            inst=q[1];i=i+q.end()-1;b,end=balanced(s,i);mapping={}
            for r in re.finditer(r'\.(\w+)\s*\(',b):v,_=balanced(b,b.index('(',r.start()));mapping[r[1]]=v.strip()
            result.append(dict(module=typ,instance=inst,parameters=par,mapping=mapping,line=s[:pos].count('\n')+1))
    return sorted(result,key=lambda x:x['line'])
# Active build overrides and generate arms, fixed by the actual top mappings.
nodes=[]
def walk(mod,path,parent='',overrides=None,mapping=None,line=None):
    env={};paramvals={}
    for k,v in mods[mod]['params'].items():
        try:env[k]=ev(v,env)
        except Exception:env[k]=v
    env.update(overrides or {});paramvals=env.copy()
    for q in re.finditer(r'\blocalparam\s+(?:integer\s+)?(\w+)\s*=\s*([^;]+);',mods[mod]['s']):
        try:env[q[1]]=ev(q[2],env)
        except Exception:pass
    env.update({'B1_W':86,'B1_DEPTH':2048,'B2_W':52,'CM_W':24,'GM_W':16,'EM_W':24,'PM_W':18,'DMM_W':22,'GEO_W':73,'CB_W':27,'GW':24,'OF_D':8}) if mod in ['rx_freq_domain','rx_bit_domain','il2_deint'] else None
    node=dict(module=mod,path=path,parent=parent,parameters=paramvals,env=env,mapping=mapping or {},line=line,source=str(mods[mod]['file'].relative_to(ROOT)))
    nodes.append(node)
    if mod in ['xfft_256','tx_xfft_256']:return
    for c in instances(mod):
        typ=c['module'];iname=c['instance'];suffix=iname
        if mod=='rx_freq_domain' and typ=='demapper':continue
        if mod=='rx_freq_domain' and typ=='demapper_soft':suffix='g_soft_dm.'+iname
        if mod=='rx_bit_domain' and typ=='viterbi_dec_ovl':continue
        if mod=='rx_bit_domain' and typ=='viterbi_dec_soft':suffix='g_soft.'+iname
        if mod=='rx_bit_domain' and typ=='il2_deint':suffix='g_il2.'+iname
        values={}
        for k,v in c['parameters'].items():
            try:values[k]=ev(v,env)
            except Exception:values[k]=v
        walk(typ,path+'/'+suffix,path,values,c['mapping'],c['line'])
walk('rx_top','rx_top');walk('tx_top','tx_top')
def ref(mod,line=None):
    p=mods[mod]['file'];rel=p.relative_to(FPGA);l=line or mods[mod]['line']
    return f'[{rel}:{l}](../../{rel}#L{l})'
def safe(s):return str(s).replace('|','\\|').replace('\n',' ')
def table(headers,rows):return '| '+' | '.join(headers)+' |\n| '+' | '.join(['---']*len(headers))+' |\n'+''.join('| '+' | '.join(safe(x) for x in row)+' |\n' for row in rows)+'\n'
def width(p,env):
    if not p['range']:return 1
    a,b=p['range'].split(':')
    return abs(ev(a,env)-ev(b,env))+1
purposes={'rx_top':'Standalone RX assembly; I1 adapter; stream and descriptor CDC; header/status export', 'rx_time_domain':'Detection, replay, CFO correction, frame-phase FSM, CP removal and FFT', 'sc_sync_rtl':'Schmidl–Cox sliding P and R sums; lag-128 sample history', 'frame_sync':'Peak/threshold detection and IQ ring replay; current magnitude uses inline squared DSP arithmetic', 'cfo_estimate':'Normalize accepted P and estimate negative phase angle', 'cfo_correct':'23-bit phase accumulator and complex rotation', 'cordic_vec':'16-stage vectoring: angle and optional magnitude', 'cordic_rot':'16-stage complex rotation, gain compensation', 'cp_fft':'32-sample CP removal, FFT wrapper and symbol-tag queue', 'xfft_256':'Xilinx FFT v9.1, 256 points, unscaled forward, natural order', 'rx_freq_domain':'B1 scheduler, local header/config, TRAIN/DMRS channel updates, equalization/CPE/soft demap and B2', 'grid_extract':'ROM-based data/pilot/null split and ordinal metadata', 'ls_chanest':'224 occupied training/DMRS bins → LS estimate and 256-bin sweep', 'mmse_eq':'MMSE complex equalizer, reciprocal ROM, metadata pipeline', 'pilot_cpe':'Pilot common phase estimate and ping-pong symbol rotation', 'header_decode_v3':'Protected two-symbol BPSK header: selection, descramble, serial hard Viterbi, CRC16, parse', 'llr_weight':'Training reference thresholds for power-of-two soft metric weighting', 'demapper_soft':'Table max-log metric, quantization and signed 4-bit LLRs', 'sync_fifo_fwft':'Single-clock memory with registered output head; overflow/underflow flags', 'cdc_async_fifo':'Gray-pointer dual-clock atomic bundle FIFO', 'cdc_reset_sync':'Asynchronous assertion, 3-clock local synchronous reset release', 'rx_bit_domain':'Descriptor geometry, coded LLR buffering, FEC, payload CRC stripping and status', 'il2_deint':'Per-symbol inner bit deinterleave; 2 symbol banks and pair output FIFO', 'viterbi_dec_soft':'K=7 rate-1/2 overlapped soft Viterbi, two traceback engines', 'deinterleaver':'Whole-frame byte matrix inverse permutation', 'rs_dec':'RS(255,223), shortened blocks; syndrome/BM/Omega/Chien/Forney; current four-buffer, eight shared multiplier version', 'tx_top':'Standalone TX assembly with two local reset pipelines and atomic stream CDC', 'tx_bit_domain':'Inline payload CRC/RS, byte interleave, convolutional encoding, padding/IL2, protected header and DMRS token schedule', 'tx_stream_cdc':'32×32 asynchronous FIFO with registered read head and local reset release', 'tx_freq_domain':'Mapper ROM, two mapped-bin banks, pilots/null/training/DMRS grids', 'tx_time_domain':'Two frequency banks, IFFT, rounding/clamp, three time banks, preamble/CP serialization and abort recovery', 'tx_ifft_engine':'Vendor AXI stream wrapper and inverse configuration', 'tx_xfft_256':'Xilinx FFT v9.1, unscaled inverse, natural order, active-low reset'}
# Preserve local report evidence, because fpga/build is ignored and replaceable.
evidence=[]
for rel in ['rx_top_impl_util.txt','rx_top_impl_util_hier.txt','rx_top_impl_timing.txt','rx_top_impl_drc.txt','vivado_tx/impl_util.txt','vivado_tx/impl_util_hier.txt','vivado_tx/impl_timing.txt','vivado_tx/cdc.txt','vivado_tx/drc.txt','rs_dec_util.txt','rs_dec_util_hier.txt','rs_dec_timing.txt','header_decode_v3_util.txt','header_decode_v3_util_hier.txt','header_decode_v3_timing.txt','ip/xfft_256/xfft_256.xci','ip/tx_xfft_256/tx_xfft_256.xci']:
    p=FPGA/'build'/rel
    if p.exists():
        dest=OUT/'evidence'/rel.replace('/','_');shutil.copyfile(p,dest);evidence.append(dict(source=str(p.relative_to(ROOT)),snapshot=dest.name,sha256=hashlib.sha256(p.read_bytes()).hexdigest()))
manifest={'commit':subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip(),'scope':'Current working-tree default RX/TX OOC hierarchy, vendor leaves; report hierarchy separately preserved', 'sources':{str(p.relative_to(ROOT)):hashlib.sha256(p.read_bytes()).hexdigest() for p in (FPGA/'rtl').rglob('*') if p.is_file()},'evidence':evidence,'nodes':[{k:v for k,v in n.items() if k!='env'} for n in nodes]}
(OUT/'audit_manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
intro='''# RTL hierarchy audit

Audited 2026-10-10 at commit `COMMIT`, including the pre-existing working-tree change to `fpga/rtl/rx/frame_sync.v`. This documentation task does not modify RTL. Source hashes and all active instance parameter/port mappings are in [audit_manifest.json](audit_manifest.json). Run `python3 fpga/docs/architecture/generate_architecture.py` to regenerate the inventory and SVGs; the reviewed narrative remains alongside the generated appendices.

## Active build and evidence limits

There is **no board-level integrated top**. The complete current PHY builds are **`rx_top`** (`vivado/impl_rx_top.tcl`, OOC) and **`tx_top`** (`vivado/tx/impl_tx.tcl`, OOC), both targeting `xc7a50tcsg325-1`. Each script synthesizes its own top before placement/routing. They do not instantiate each other. The system design document specifies a board with speed grade -2 and AD9364; the actual measurements use -1. External radio/host shapes in the diagrams denote abstract RTL boundaries, not pin-level RF or PCIe interfaces.

`vivado/synth_rx_top.tcl` is a stale alternative: it sets the same top but omits `demapper_soft.v` and `llr_weight.v`, needed by `LLR_W=4`. Use the implementation script's source list for a complete default build. `synth_any.tcl`, `impl_block.tcl`, `synth_sc_sync.tcl` and `synth_cp_fft.tcl` are block-only measurement entry points, not alternative integrated modems. `sim_fft.tcl` and testbench tops are simulation flows. No active build reads `rtl/vendor/`.

Local Oct 10 routed reports exist; preserved copies are in [evidence/](evidence/). **They are not proof of current source timing/resource closure.** RX report includes `u_td/u_fs/u_mag` (CORDIC), which the dirty `frame_sync.v` removes. It also reports `u_rs/ds_reg` timing endpoints absent from the current shared-multiplier `rs_dec.v`. Some FIFO instances are optimized/absorbed into parents in synthesis. Current source hierarchy and reported synthesized hierarchy must therefore be kept distinct. Vendor internal hierarchy, including parameterized butterfly/PE generate instances, is recorded exhaustively in the preserved hierarchical reports; generated encrypted vendor implementations are treated as opaque library dependencies for port semantics.

The historical documents `rx_modular_architecture.md`, `2026-10-05-hdl-rx-tx-status.md` and TX report notes mix multiple revisions. This audit follows port declarations, instantiated modules and statements, not old comments. RS/CRC/IL2/DMRS are implemented in current RTL. Header decoding is local to FD.

## Reviewed source hierarchy

INSTANCE_COUNTS

Paths below include generate scopes; defaults are expanded through parent overrides. Source links point to declarations; the port-map appendices give instantiation locations. TD/FD use `rx_top.clk/rst`; BIT uses `rx_top.clk_bd/rst_bd` (reset synchronizer); TX BIT uses `clk_bit/br[1]`, FD/TD `clk_sample/sr[1]`, CDC uses both clocks and `arst`. All leaf arithmetic uses its parent's clock/reset; RX FFT core has **no reset port** in its current XCI configuration.

'''.replace('COMMIT',manifest['commit'])
rx=[n for n in nodes if n['path'].startswith('rx_top')];tx=[n for n in nodes if n['path'].startswith('tx_top')]
intro=intro.replace('INSTANCE_COUNTS',f'{len(rx)-1} RX and {len(tx)-1} TX instantiated module occurrences: **{len(nodes)-2} total**, excluding the two roots and vendor internal hierarchy; **{len(set(n["module"] for n in nodes))} distinct module types** including roots and two vendor cores. Counts describe current source, not optimized netlist cell counts.')
hier=intro+table(['Instance path / parent','Module purpose','Source','Configured parameters'],[(n['path'],purposes[n['module']],ref(n['module']),', '.join(f'{k}={v}' for k,v in n['parameters'].items()) or 'none') for n in nodes])
hier+='''## Generate and feature selection

`rx_top` fixes `LLR_W=4`, `CB_DEPTH=4096`, `IL2=1`; FD elaborates `g_soft_dm.u_dm`, BIT `g_soft.u_vit` and `g_il2.u_il2`. The hard demapper and hard overlapped Viterbi generate arms are inactive. `g_llr[0..5].g_s` packs the six soft lanes (assignments, no module instances). Viterbi's trellis/minimum-tree/traceback generate and loop bodies describe replicated arithmetic/storage, not further RTL modules. CORDIC stage arrays represent 16 pipeline stages. No puncturing or depuncturing is instantiated. Payload profile is fixed to CRC16 + RS m8 + convolutional v27 rate 1/2. All TX CRC/RS/conv/interleave/header functions are **inline RTL in `tx_bit_domain`**, not separate IP modules.

Top RX parameters: IQ16, ACC48, FFT32, CE20, EQ18, ANGLE16, BUF_W12, 128 body symbols, FFT→CE/EQ arithmetic shifts 3. FFT size 256, CP32, 1 training + 2 header symbols, 216 data + 8 pilots + 32 nulls. Changing top width parameters does not regenerate the fixed-width vendor core or ROM tables; these are not general-purpose arbitrary-width switches.

## Memory and FIFO inventory

The following table lists declared arrays, including pipeline/register arrays and configuration tables. These are **logical storage declarations**, not inferred BRAM claims; physical counts come only from reports. Scalars/head/skid registers are described in the domain notes. `sync_fifo_fwft` has DEPTH memory words **plus one registered head**: `full` counts stored memory only, while `level` includes the head, so effective occupancy can reach DEPTH+1. Comments calling this exactly DEPTH entries are imprecise.

'''
memrows=[]
for n in nodes:
    if n['module'] in ['xfft_256','tx_xfft_256']:continue
    for m in re.finditer(r'\breg\s+(signed\s+)?(?:\[([^]]+)\]\s+)?(\w+)\s*((?:\[[^]]+\]\s*)+)\s*;',mods[n['module']]['s']):
        rng=m[2] or '0:0';dims=re.findall(r'\[([^]]+)\]',m[4]);sz=[]
        try:w=width({'range':rng},n['env'])
        except Exception:w=rng
        for d in dims:
            try:sz.append(str(width({'range':d},n['env'])))
            except Exception:sz.append(d)
        memrows.append((n['path']+'.'+m[3],w,' × '.join(sz),ref(n['module'],mods[n['module']]['s'][:m.start()].count('\n')+1)))
hier+=table(['Storage path','Word bits','Declared words / dimensions','Source'],memrows)
hier+='''## Domain implementation notes

RX TD: `sc_sync_rtl` retains 257 IQ history samples; four-cycle valid pipeline after S0b. `frame_sync` ring holds 4096 complex IQ16 samples, replays only written samples, and waits for accepted-candidate CFO load. Current inline magnitude pipeline has three registered stages, saturated signed 25-bit P/R inputs, three squares and 51-bit comparison. It has no `u_mag` instance. `FRAME_LEN=256+(1+2+128)*288=37984` is the maximum replay count, not ring depth. `THRESH_NUM/DEN` remain parameters but the current squared threshold is hardwired shifts approximating 0.3027×(R/2)^2. `SC_LATENCY=4`, STAGES16 remains legacy in the current magnitude implementation. `fsq_*` registers replay before CORDIC rotation. The TD phase FSM skips the no-CP preamble, tags TRAIN/HEADER/BODY, strips CP and emits natural bins. CP/FFT tag queue is four 2-bit entries without explicit full/empty checks; its overflow output is disconnected at the wrapper.

RX FD: B1 86×2048 memory + head, B2 52×512 + head, CPE metadata24×512 + head. H store is single-bank complex EQ18, 216 data and 8 pilot ordinals. Training and DMRS use the same 224-bin LS path, then `u_grid_h` writes the H stores. Header waits for its frame's completed H. Body waits for local valid profile/geometry and soft weight; data after DMRS waits for refreshed H. Separate data and pilot equalizers preserve streaming. CPE buffers two 216-item symbols; header bypasses CPE/demapper and enters local `u_hdec` directly as hard BPSK signs. `u_hdec` has two 64×6 metric register banks and 512×32 decision RAM (only 268 decision words used), 32 ACS states/clock. Soft demapper ROM2048×36, channel thresholds40×4. Profile/config tables have four fseq entries.

RX BIT: geometry73×4, CB27×4096, fseq2×4, RS ingress8×8 FIFOs, all with registered heads. IL2 has two 216×24 LLR banks and output27×8 FIFO. Unpack/skid produces one signed LLR pair8 per cycle. Viterbi uses PM10, NORM0, OPT1, TB_DISCARD42, TB_GROUP42, RAM_AW8 (two 256×64 survivor memories). Byte packer holds one pending byte. Outer deinterleaver8×16384 buffers the whole coded frame. Current RS uses **four** 256-byte codeword buffers (bm0..bm3), syndrome and polynomial register arrays, eight shared variable GF multipliers for BM/Omega, pipelined Chien/Forney; zero syndromes skip correction. CRC16 is inline in BIT; bytes are released before final validity status.

TX: packet8×32768 consists of two 16384-byte banks; payload max8191 bytes subject to ≤128 data+DMRS symbols (MAX_BYTES is declared but not an explicit legality comparator). CRC key bytes go through the same RS LFSR. Byte interleave happens on packet read before conv encoding. `bitbuf`2048×2 contains two 1024-pair banks; pad precedes per-symbol IL2. Header is constructed after capture/geometry in the actual FSM (old comments about concurrent header encoding are stale). Crossing32×32 LUTRAM + read register. FD mapped512×32 holds two symbols; mapper256×32, grid256×2, data-bin216×8, training256×32 ROMs. TD frequency512×32 and time768×32 (three banks), preamble256×32. Inverse output25-bit components are registered, rounded with net divide128 (IFFT /256 and Q14→Q15), saturated to IQ16. CP serializes samples224..255 then0..255; underrun/bad-symbol cuts frame and drains remaining symbols.

## Xilinx IP and CDC

Only active vendor IP: `xfft_256` in RX `cp_fft.fft_inst` and `tx_xfft_256` in TX `tx_ifft_engine.core`. Both XCI files select xfft9.1, 256-point pipelined streaming, fixed16 input/phase factors, unscaled, truncation, natural order, nonrealtime. RX forward config8'h01, no core reset; TX inverse8'h00 and `aresetn(!rst)`. Vendor AXI interfaces are private to these wrappers. Custom PHY interfaces are not AXI4-Stream.

RX `u_i2_cdc`: WIDTH52 DEPTH16; `u_dsc_cdc`: WIDTH107 DEPTH4; Gray pointers synchronize through two flops. Descriptor write-ready is disconnected; sustained frame/descriptor capacity is assumed, no overflow flag. RX reset synchronizer STAGES3; no `cdc_bundle` instance remains. RX XDC uses asynchronous clock groups and then broad max delays: verify exception precedence, because asynchronous grouping masks interclock timing and the report has no interclock rows. No RX Gray bus-skew constraint is present. TX Gray pointers have source-period max-delay and bus-skew constraints, memory→read-register max-delay applied post-synth; TX common `arst` releases through two local flops. Board clock-generation and RF-clock CDC are absent; top clocks are supplied externally.

## Not active in default builds

'''
active={n['module'] for n in nodes}
inactive=[]
for k,v in mods.items():
    if k in active:continue
    reason='Legacy imported arithmetic/FIFO helper; not read by PHY build scripts' if '/vendor/' in str(v['file']) else {'demapper':'Inactive LLR_W=1 FD generate alternative','viterbi_dec_ovl':'Inactive LLR_W=1 BIT generate alternative','viterbi_dec':'Legacy non-overlapped payload decoder / standalone tests','header_decode':'Legacy unprotected header format / standalone tests','crc_gen':'Standalone CRC unit; active header/payload CRC are inline','cdc_bundle':'Legacy control CDC; no BIT→FD config crossing'}.get(k,'Not instantiated in default RX/TX roots')
    inactive.append((k,reason,ref(k)))
hier+=table(['Repository module','Classification','Source'],inactive)
hier+='All modules in `fpga/tb/rx/` and `fpga/tb/tx/` are simulation-only (including debug/capture wrappers); `tb/rx/stubs/xfft_256.v` and `tb/tx/tx_xfft_256_model.v` replace vendor cores only in simulation. `gen_viterbi_ip.tcl` generates experimental vendor Viterbi IP that is not instantiated by the current chain. No PCIe endpoint/DMA, AD9361 LVDS/CMOS interface, MAC, RISC-V, SPI, CSR bus, interrupt controller, clock wizard/MMCM, USB or HyperRAM integration exists in the active hierarchy. See the separate planned region in the top diagram.\n\n## Complete instantiated port mappings\n\nExact mappings for every current-source instance follow. Empty mapping means intentionally unconnected. Expressions are copied from the parent RTL. Synthesis may remove unused ports/storage; this is source hierarchy evidence.\n\n'
# Full exact port lists and parent maps also furnish an interface trace ledger.
appendix='\n## Complete module port and connection ledger\n\nEvery top/domain/leaf port below uses the configured instance widths. `input` means parent expression → instance; `output` means instance → parent expression. Clock/reset ports explicitly specify local ownership. This ledger includes infrastructure connections and intentionally open outputs. Domain-level semantic contracts precede it.\n\n'
portcount=0
for n in nodes:
    if n['module'] in ['xfft_256','tx_xfft_256']:
        hier+=f'### {n["path"]}\n\nVendor leaf, instantiated in {ref(nodes[[x["path"] for x in nodes].index(n["parent"])]["module"],n["line"])}.\n\n'+table(['Core port','Parent expression'],n['mapping'].items());continue
    loc=ref(n['module']);parent=next((x for x in nodes if x['path']==n['parent']),None)
    header=f'### {n["path"]}\n\nDeclaration {loc}'+(f'; mapping {ref(parent["module"],n["line"])}' if parent else '; external RTL boundary')+'.\n\n'
    rows=[]
    for p in mods[n['module']]['ports']:
        try:w=width(p,n['env'])
        except Exception as ex:
            print(n['path'],p['range'],repr(ex),n['env'].get('BODY_BUF_SYMS'),macros.get('FFT_SIZE'));w='expression: '+str(p['range'])
        assert isinstance(w,int), (n['path'],p,w)
        signal=n['mapping'].get(p['name'],'external top port' if not parent else 'not mapped') or 'OPEN'
        typ='clock/reset' if p['name'] in ['clk','clk_bit','clk_sample','wclk','rclk','rst','arst','wrst','rrst','rst_in','rst_out'] else ('handshake/control/status' if re.search('valid|ready|last|start|end|done|err|status|ok|full|overflow|underflow|pop|push|ce|active|cfg|dsc|hdr|fseq|sym|stype|bin|sc|level|hwm',p['name']) else 'data')
        rows.append((p['name'],p['direction'],w,'signed' if p['signed'] else 'unsigned / bit vector',typ,signal));portcount+=1
    appendix+=header+table(['Exact port','Direction','Bits','Representation','Class','Parent connection / external signal'],rows)
    if parent:hier+=header+table(['Exact port','Direction','Bits','Parent connection'],[(r[0],r[1],r[2],r[5]) for r in rows])
(OUT/'rtl_hierarchy.md').write_text(hier)
(OUT/'interface_ledger.md').write_text('# Source interface ledger\n\nGenerated supplemental ledger; the semantic contracts are in [hdl_interface_spec.md](hdl_interface_spec.md).\n'+appendix)
print(json.dumps({'RX_instances':len(rx)-1,'TX_instances':len(tx)-1,'distinct_types':len(active),'port_rows':portcount,'storage_arrays':len(memrows)}))

# Native SVG layout: fixed readable typography, explicit routing, no raster assets.
COL={'td':'#d9edff','fd':'#eadffd','bit':'#ddf2dc','mem':'#fff2bc','ctrl':'#ffe2bf','clock':'#e2e6eb','ext':'#245788'}
class SVG:
    def __init__(self,name,w,h,title,subtitle):
        self.name=name;self.w=w;self.h=h;self.nodes={};self.parts=[f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}"><title>{html.escape(title)}</title><desc>Source-traceable custom PHY block design. Dashed control, solid data, dotted clock/reset. Current working-tree hierarchy; no integrated board top.</desc><defs><marker id="data" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 Z" fill="#284a6b"/></marker><marker id="ctrl" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 Z" fill="#b37228"/></marker><marker id="clock" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto"><path d="M0,0 L10,5 L0,10 Z" fill="#727b86"/></marker></defs><rect width="100%" height="100%" fill="#f6f8fb"/>']
        self.text(35,39,title,27,True);self.text(35,69,subtitle,15)
    def text(self,x,y,s,size=14,bold=False,color='#203548',anchor='start'):
        self.parts.append(f'<text x="{x}" y="{y}" font-family="DejaVu Sans,Arial,sans-serif" font-size="{size}" font-weight="{700 if bold else 400}" fill="{color}" text-anchor="{anchor}">{html.escape(str(s))}</text>')
    def group(self,x,y,w,h,title,detail,color='#c2cedc',planned=False):
        self.parts.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="10" fill="#ffffff" stroke="{color}" stroke-width="2"'+(' stroke-dasharray="10 6"' if planned else '')+'/>')
        self.text(x+18,y+29,title,18,True);self.text(x+18,y+52,detail,13)
    def node(self,key,x,y,w,title,lines,kind='td',h=112):
        self.nodes[key]=(x,y,w,h);c=COL[kind];tc='#ffffff' if kind=='ext' else '#203548'
        self.parts.append(f'<g id="{key}"><rect x="{x}" y="{y}" width="{w}" height="{h}" rx="5" fill="{c}" stroke="#506880" stroke-width="1.4"/><path d="M{x},{y+31} H{x+w}" stroke="#879aab"/></g>')
        self.text(x+12,y+22,title,15,True,tc)
        for i,line in enumerate(lines):self.text(x+12,y+53+i*20,line,13,False,tc)
        # IP-integrator style connection squares.
        for px in [x,x+w]:self.parts.append(f'<rect x="{px-3}" y="{y+h/2-3}" width="6" height="6" fill="#fff" stroke="#506880"/>')
    def at(self,key,side='r'):
        x,y,w,h=self.nodes[key];return {'l':(x,y+h/2),'r':(x+w,y+h/2),'t':(x+w/2,y),'b':(x+w/2,y+h)}[side]
    def edge(self,a,b,label='',kind='data',sa='r',sb='l',via=None,labelat=None):
        pts=[self.at(a,sa)]+(via or [])+[self.at(b,sb)];self.line(pts,label,kind,labelat)
    def line(self,pts,label='',kind='data',labelat=None):
        color={'data':'#284a6b','ctrl':'#b37228','clock':'#727b86'}[kind];dash={'data':'','ctrl':' stroke-dasharray="7 5"','clock':' stroke-dasharray="2 5"'}[kind]
        points=' '.join(f'{x},{y}' for x,y in pts)
        self.parts.append(f'<polyline points="{points}" fill="none" stroke="{color}" stroke-width="{2 if kind!="clock" else 1.5}"{dash} marker-end="url(#{kind})"/>')
        if label:
            if labelat:x,y=labelat
            else:x,y=((pts[0][0]+pts[-1][0])/2,(pts[0][1]+pts[-1][1])/2-9)
            lw=len(label)*7+14
            self.parts.append(f'<rect x="{x-lw/2}" y="{y-15}" width="{lw}" height="20" rx="3" fill="#fff" opacity=".95"/>');self.text(x,y,label,12,False,color,'middle')
    def legend(self,y):
        x=40
        for k,label in [('td','TD'),('fd','FD'),('bit','BIT / FEC'),('mem','FIFO / memory'),('ctrl','Control / status'),('clock','Clock / reset'),('ext','External RTL boundary')]:
            self.parts.append(f'<rect x="{x}" y="{y-13}" width="18" height="18" fill="{COL[k]}" stroke="#506880"/>');self.text(x+25,y+1,label,13);x+=len(label)*8+70
        self.text(40,y+31,'Solid arrows: data   |   dashed: control / flow control   |   dotted: clock/reset   |   inline = implemented logic, not another module',13)
    def save(self):
        (OUT/self.name).write_text('\n'.join(self.parts)+ '\n</svg>\n')

s=SVG('spectracuda_top_level.svg',1900,1190,'Spectracuda FPGA — implemented PHY tops and integration boundary','XC7A50T-1 OOC RX / TX • source audit 2026-10-10 • no combined FPGA system top • frequencies below are constraint targets')
s.group(30,110,1840,325,'RX: rx_top','clk/rst TD+FD; clk_bd/rst_bd BIT • left → right • interfaces are custom streams')
s.node('iq',55,210,190,'RX IQ port',['in_i / in_q signed16','in_valid; no ready'],'ext')
s.node('td',320,210,250,'u_td : rx_time_domain',['sync / replay / CFO / FFT','IQ ring4096 + FFT tag4'],'td')
s.node('fd',670,210,270,'u_fd : rx_freq_domain',['B1 → H / eq / CPE / LLR','LOCAL header_decode_v3','B1:86×2048; B2:52×512'],'fd',132)
s.node('cdc',1050,200,230,'u_i2_cdc',['cdc_async_fifo','52×16; clk → clk_bd'],'mem')
s.node('bd',1400,210,250,'u_bd : rx_bit_domain',['CB4096 → IL2 → Viterbi','byte deint → RS → CRC'],'bit')
s.node('pkt',1710,210,145,'RX packet',['out_unit[7:0]','valid/last/status','no ready'],'ext',132)
s.edge('iq','td','IQ32 + valid');s.edge('td','fd','I1:86b');s.edge('fd','cdc','I2:52-bit');s.edge('cdc','bd','I2:52b');s.edge('bd','pkt','byte8')
s.node('hd',1060,345,230,'u_dsc_cdc',['descriptor107×4','w_ready OPEN'],'mem',78)
s.edge('fd','hd','HD107','ctrl','b','l',via=[(805,384)],labelat=(940,374));s.edge('hd','bd','HD107','ctrl','r','b',via=[(1525,384)])
s.edge('fd','td','C1 valid/fseq/body8 • same clk','ctrl','t','t',via=[(805,174),(445,174)],labelat=(625,165))
s.line([(340,407),(925,407)],'clk/rst → TD + FD','clock',labelat=(630,404));s.line([(1420,407),(1640,407)],'clk_bd / rst_bd','clock',labelat=(1520,407))
s.group(30,465,1840,330,'TX: tx_top','clk_bit/br[1] BIT; clk_sample/sr[1] FD+TD • right → left • CRC/FEC functions are inline in BIT')
s.node('txiq',55,580,190,'TX IQ port',['out_i / out_q signed16','sample_ce demand','valid / active / fseq'],'ext',132)
s.node('txtd',320,580,250,'time_domain : TX TD',['IFFT + CP32 + preamble','freq2 banks / time3 banks'],'td')
s.node('txfd',670,580,270,'freq_domain : TX FD',['mapper / pilot / DMRS grid','mapped2 symbol banks'],'fd')
s.node('txcdc',1050,580,230,'crossing',['tx_stream_cdc32×32','clk_bit → clk_sample'],'mem')
s.node('txbit',1400,580,250,'bit_domain : TX BIT',['CRC → RS → byte IL','conv → pad → IL2','header / DMRS tokens'],'bit',132)
s.node('txpkt',1710,580,145,'TX input',['cfg valid/ready','byte8 / last','valid/ready'],'ext',132)
s.edge('txpkt','txbit','T0:byte8','data','l','r');s.edge('txbit','txcdc','T1:32-bit','data','l','r');s.edge('txcdc','txfd','32-bit','data','l','r');s.edge('txfd','txtd','T2:56b','data','l','r');s.edge('txtd','txiq','IQ32','data','l','r')
s.node('resets',750,727,530,'Reset / clocks — implemented inline logic',['TX br/sr release2 clocks; RX u_rst_bd release3 clocks'],'clock',62)
s.line([(460,750),(720,750)],'clk_sample / sr[1] → TD+FD','clock',labelat=(580,751));s.line([(1310,750),(1610,750)],'clk_bit / br[1] → BIT','clock',labelat=(1460,751))
s.text(65,820,'Control/status are direct top ports: RX header, fd_err/bd_err/HWM; TX cfg/user, sticky errors/abort_count. No CSR bus or interrupt module.',14)
s.group(30,850,1840,220,'PLANNED / NOT YET INTEGRATED','These blocks are absent from both active PHY hierarchies; placements show intended integration scope only.','#bf8c43',True)
for i,(title,lines) in enumerate([('AD9361 / AD9364 RFIC',['external transceiver','LVDS/CMOS HDL + RF CDC']),('Host transport',['PCIe endpoint / DMA','USB / host streaming']),('MAC / lower-MAC CPU',['RX/TX framing integration','RISC-V + packet scheduling']),('Control / debug',['CSRs / SPI / interrupts','host-domain status CDC']),('Board infrastructure',['clock generation / reset','HyperRAM / I/O constraints'])]):s.node('plan'+str(i),60+i*360,935,325,title,lines,'ctrl',100)
s.legend(1110);s.save()

s=SVG('rx_phy_detailed.svg',1900,2250,'Spectracuda RX — current source hierarchy and interfaces','rx_top defaults: IQ16 / FFT32 / EQ18 / LLR4 / IL2=1 • panels expand actual instances; inline storage/FSM marked explicitly')
s.group(30,105,1840,500,'RX TD — u_td : rx_time_domain • clk/rst','Current frame_sync uses inline squared magnitude; the routed report still contains old u_mag CORDIC.')
s.node('iq',55,230,180,'IQ input',['signed16 +16','in_valid only'],'ext')
s.node('sync',305,230,245,'u_sync : sc_sync_rtl',['Schmidl–Cox lag128','history257 IQ / ACC48'],'td')
s.node('fs',635,230,275,'u_fs : frame_sync',['peak/threshold; ring4096','replay gating + P snapshot','inline3-stage squared metric'],'td',132)
s.node('cor',1015,230,270,'u_cfo_cor : cfo_correct',['rot_inst : cordic_rot','phase accumulator23','replay fsq registers inline'],'td',132)
s.node('fft',1380,230,275,'u_fft : cp_fft',['CP32 drop / tag FIFO4×2','fft_inst : xfft_256','256-point unscaled FFT'],'td',132)
s.node('i1',1700,230,145,'I1 output',['IQ32 +32','bin8 / stype2','FFT valid/sof'],'ext',132)
s.edge('iq','sync','IQ32');s.edge('sync','fs','P/R48 ×3');s.edge('fs','cor','replay IQ32');s.edge('cor','fft','IQ32');s.edge('fft','i1','IQ64')
s.edge('iq','fs','IQ capture branch','data','t','t',via=[(145,190),(772,190)],labelat=(435,180))
s.node('est',640,430,310,'u_cfo_est : cfo_estimate',['P48 normalization','atan_inst : cordic_vec20','angle16 → negative d_phase'],'td',132)
s.edge('fs','est','det_p48×2 / detected','data','b','t');s.edge('est','cor','d_phase16 / loaded','ctrl','r','b',via=[(980,496),(980,388),(1150,388)],labelat=(1045,380))
s.node('tdfsm',1070,445,390,'Inline TD phase / top adapter',['PRE256 / TRAIN1 / HEADER2 / BODY≤128','rx_top: i1_sym8 / i1_fseq2 / frame_start'],'ctrl',94)
s.edge('tdfsm','fft','slot stype / sof','ctrl','t','b',via=[(1265,402),(1517,402)],labelat=(1390,400))
s.text(60,580,'C1 from FD: held cfg_body_syms8/valid, qualified by rx_top td_fseq. No TD in_ready; no I1 frame_end; core overflow is not exported.',14)

s.group(30,640,1840,900,'RX FD — u_fd : rx_freq_domain • clk/rst','TRAIN0 / HEADER1 / BODY2 → local DATA3 or DMRS4 • B1 handles dependencies; only B2 sees output backpressure')
s.node('b1',55,760,245,'u_b1 : sync_fifo_fwft',['86×2048 + registered head','inline release/classifier','fseq config table4 entries'],'mem',132)
s.node('grid',380,760,255,'u_grid : grid_extract',['FFT32 data/pilot split','sc8 + meta16','null bins discarded'],'fd',132)
s.node('eq',725,760,250,'u_eq_data : mmse_eq',['HEADER + DATA; EQ18 Q12','meta24 / |H|²36'],'fd')
s.node('cpe',1080,760,285,'u_cpe : pilot_cpe',['DATA only; two216 buffers','u_vec : cordic_vec22','u_rot : cordic_rot18'],'fd',132)
s.node('dm',1470,760,345,'g_soft_dm.u_dm',['demapper_soft: EQ18 → LLR4×6','ROM2048×36 / 6-clock pipeline','weight kcnt0..4; metadata22'],'fd',132)
s.edge('b1','grid','FFT64 + meta');s.edge('grid','eq','data IQ36');s.edge('eq','cpe','DATA IQ36');s.edge('cpe','dm','Q12 complex36')
s.node('ce',385,1010,265,'u_ce : ls_chanest',['TRAIN + DMRS224 bins','20-bit input / H18 output','H sweep256 bins'],'fd',132)
s.node('gh',725,1010,250,'u_grid_h : grid_extract',['H18 data/pilot split','last1 / sc8'],'fd')
s.node('hstore',725,1190,250,'Inline H store',['complex18 data216','complex18 pilot8','single bank / h_fseq'],'mem',112)
s.node('eqp',1080,1010,285,'u_eq_pilot : mmse_eq',['DATA pilots only','EQ18 Q12 / metadata18'],'fd')
s.edge('grid','ce','occupied TRAIN/DMRS','data','b','t');s.edge('ce','gh','H36 / bin8');s.edge('gh','hstore','H36 / sc8','data','b','t')
s.edge('hstore','eq','H36 data[sc]','data','t','b',via=[(990,1165),(990,933),(850,933)],labelat=(975,965))
s.edge('hstore','eqp','H36 pilots','data','r','b',via=[(1222,1246)],labelat=(1090,1238))
s.edge('grid','eqp','pilot IQ36','data','b','l',via=[(507,958),(1042,958),(1042,1066)],labelat=(780,950))
s.edge('eqp','cpe','pilot IQ36','data','t','b')
s.node('hdec',55,1145,555,'u_hdec : header_decode_v3',['HEADER hard BPSK sign → select268 / descramble','inline Viterbi32 states/clock → CRC16 / parsed fields','2×64×6 metric registers; decisions512×32 RAM'],'bit',132)
s.edge('eq','hdec','HEADER:~eqd_re[17] + valid/sof','data','b','t',via=[(850,926),(330,926)],labelat=(540,919))
s.node('cfg',55,1330,555,'Inline header geometry / config publication',['CRC4 / FEC0=2 / FEC1=1; byte-aligned len; body≤128','QPSK/16/64; DMRS off/16/32/64; cfg/dsc publication'],'ctrl',112)
s.edge('hdec','cfg','fields + done','ctrl','b','t');s.edge('cfg','b1','local config / DMRS/H gates','ctrl','l','l',via=[(43,1386),(43,826)],labelat=(162,975))
s.node('weight',1080,1240,285,'u_llr_weight',['header1 |H|² reference','thresholds40×4 / fseq','inline kcnt from each |H|²'],'fd',112)
s.edge('eq','weight','|H|²36 + fseq','data','r','t',via=[(1010,816),(1010,1180),(1222,1180)],labelat=(1110,1170))
s.edge('weight','eq','threshold40×4 → inline kcnt','ctrl','r','t',via=[(1400,1296),(1400,713),(850,713)],labelat=(1110,705))
s.node('meta',1080,1400,285,'u_cpe_meta : FIFO',['24×512 + head','kcnt / sym / fseq / sc','beside CPE, 1:1 in order'],'mem',112)
s.edge('eq','meta','metadata24','data','b','l',via=[(850,920),(1022,920),(1022,1456)],labelat=(970,1440));s.edge('meta','dm','aligned sc/sym/fseq/kcnt','data','r','b',via=[(1840,1456),(1840,925),(1642,925)],labelat=(1640,1446))
s.node('b2',1470,1050,345,'u_b2 : sync_fifo_fwft',['52×512 + registered head','LLR groups + markers','bounded output stalls'],'mem',132)
s.edge('dm','b2','LLR24 + metadata28','data','b','t');s.text(1490,1230,'I2: DATA only → CDC → BIT',15,True);s.text(1490,1260,'No header/DMRS groups on I2',14);s.text(1490,1450,'C1 → TD length (functional control)',14);s.text(1490,1476,'HD107 → descriptor CDC (forward)',14)

s.group(30,1580,1840,515,'RX BIT — u_bd : rx_bit_domain • clk_bd/rst_bd','LLR4 / CB_DEPTH4096 / IL2=1 • all FEC in fabric • no header decoder in BIT • output bytes precede CRC/RS status')
s.node('rxcdc',55,1680,220,'u_i2_cdc / u_dsc_cdc',['52×16 / 107×4','cdc_async_fifo','u_rst_bd release3 clocks'],'mem',132)
s.node('cb',350,1680,230,'u_cb : FIFO',['LLR groups27×4096','inline unpack/skid sym8'],'mem')
s.node('il2',665,1680,250,'g_il2.u_il2 : il2_deint',['two216×24 symbol banks','u_of : FIFO27×8','one soft pair per item'],'bit',132)
s.node('vit',1000,1680,300,'g_soft.u_vit',['viterbi_dec_soft / PM10','TB42+42 / OPT1 / NORM0','two256×64 survivor banks'],'bit',132)
s.node('di',1400,1680,240,'u_di : deinterleaver',['inline bit→byte packer','whole-frame8×16384'],'bit')
s.node('rs',1400,1900,240,'u_rs : rs_dec',['four256-byte buffers','BM/Omega8 shared GF','Chien/Forney pipeline'],'bit',132)
s.node('o1',1700,1900,150,'O1 output',['inline CRC16','byte8/last','CRC/RS status'],'ext',132)
s.edge('rxcdc','cb','I2:52');s.edge('cb','il2','27-bit head');s.edge('il2','vit','sym8 pair');s.edge('vit','di','bit1 → byte8')
s.node('rq',1700,1680,150,'u_rq : FIFO',['byte8×8','RS input credit'],'mem',112)
s.edge('di','rq','byte8');s.edge('rq','rs','byte8 valid/ready','data','b','r',via=[(1775,1850),(1670,1850),(1670,1966)],labelat=(1730,1840));s.edge('rs','o1','byte8')
s.node('geo',350,1900,525,'Inline descriptor geometry + queues',['u_geo : FIFO73×4; u_fq : FIFO2×4','P / E / coded bits / rows / cols; start on first DATA','No fseq in geometry queue; order association required'],'ctrl',132)
s.edge('rxcdc','geo','HD107','ctrl','b','l',via=[(165,1966)],labelat=(252,1957));s.edge('geo','vit','start / bits18 / last','ctrl','r','b',via=[(1150,1966)],labelat=(1025,1957))
s.text(920,2060,'BIT in_ready → CDC capacity → FD out_ready: flow control only; no functional BIT→FD feedback.',13)
s.edge('i1','b1','I1:86b after top metadata adapter','data','b','t',via=[(1772,620),(177,620)],labelat=(1100,613));s.edge('b2','rxcdc','I2:52b • clk→clk_bd','data','r','t',via=[(1850,1116),(1850,1560),(165,1560)],labelat=(1140,1552));s.edge('cfg','geo','HD107 through u_dsc_cdc','ctrl','b','t',via=[(330,1550),(317,1550),(317,1875),(612,1875)],labelat=(505,1868));s.legend(2140);s.save()

s=SVG('tx_phy_detailed.svg',1900,1740,'Spectracuda TX — inline algorithms, actual module hierarchy','tx_top → bit_domain / crossing / freq_domain / time_domain / ifft / core • data flows right → left • custom T0/T1/T2')
s.group(30,105,1840,560,'TX BIT — bit_domain : tx_bit_domain • clk_bit/br[1]','CRC/RS/header/conv/interleavers are inline RTL, not instantiated child modules. No puncturing. Two packet banks overlap capture/emission.')
s.node('tin',1670,220,190,'T0 input',['cfg len16/mod3','DMRS2/user48/fseq2','byte8 valid/ready/last'],'ext',132)
s.node('crc',1300,220,265,'Inline CRC16 + RS encoder',['payload CRC +2 key bytes','RS LFSR32 parity registers','32-cycle parity insertion'],'bit',132)
s.node('packet',930,220,270,'packet memory',['8×32768 = two16K banks','RS-coded captured frame','per-bank geometry/descriptors'],'mem',132)
s.node('outer',570,220,260,'Inline byte interleaver',['column-major packet read','skip virtual cells','prefetch next byte'],'bit',132)
s.node('conv',215,220,260,'Inline conv_v27 encoder',['K7 / rate1/2 /171,133','6 zero tail + symbol pad','one trellis step/clk'],'bit',132)
s.edge('tin','crc','payload8','data','l','r');s.edge('crc','packet','RS-coded bytes8','data','l','r');s.edge('packet','outer','coded bytes8','data','l','r');s.edge('outer','conv','byte8 / MSB first','data','l','r')
s.node('symbuf',220,435,290,'bitbuf memory + inline IL2',['2048×2; two symbol banks','per-symbol column-major bit read','T1 group bits[0] first'],'mem',132)
s.edge('conv','symbuf','pairs2 / padded','data','b','t')
s.node('headgen',930,435,600,'Inline protected header + TRAIN/DMRS scheduler',['112 info + CRC16 → conv_v27 + tail →268 bits','scramble mask +432 BPSK selection/filler slots','TRAIN/DMRS n=0 token; DATA n=2/4/6'],'ctrl',132)
s.edge('tin','headgen','cfg fields / geometry','ctrl','b','r',via=[(1765,501)],labelat=(1620,491));s.edge('headgen','symbuf','inline output FSM selects token/header/data','ctrl','l','r',labelat=(720,491))
s.text(60,630,'Actual order: payload → CRC → RS → byte interleave → conv → pad → inner bit interleave. Header coding follows full capture/geometry.',14)

s.group(30,705,1840,350,'TX CDC + FD — crossing / freq_domain','crossing: clk_bit→clk_sample, common arst, local2-clock releases • FD: clk_sample/sr[1] • TRAIN/DMRS expand to full known grids')
s.node('cross',1550,830,280,'crossing : tx_stream_cdc',['WIDTH32 / DEPTH32 LUTRAM','registered read head','Gray ptr2-flop sync'],'mem',132)
s.node('map',1150,830,285,'Inline constellation mapper',['mapper256×32 ROM','n1/2/4/6 → BPSK/QAM','T1 bits6 → IQ16 Q14'],'fd',132)
s.node('mapped',745,830,295,'mapped symbol banks',['512×32 = two256-bin banks','data_bin216×8 ROM','sc/meta/n validation'],'mem',132)
s.node('gridtx',350,830,285,'Inline subcarrier grid output',['kind256×2 / training256×32','8 pilots +1 /32 nulls','TRAIN / DMRS reuse training'],'fd',132)
s.node('t2',65,830,190,'T2 output',['Q14 complex32','bin8 + metadata','valid/ready / bad'],'ext',132)
s.edge('cross','map','T1:32-bit','data','l','r');s.edge('map','mapped','complex32','data','l','r');s.edge('mapped','gridtx','complex32','data','l','r');s.edge('gridtx','t2','IQ32','data','l','r')
s.edge('symbuf','cross','T1 packed32 / valid-ready','data','b','t',via=[(365,688),(1690,688)],labelat=(1200,680))
s.text(650,1025,'Pilot bins:1,33,65,97,159,191,223,255. T2 emits all256 bins in natural order; out_bad retained for whole symbol.',13)

s.group(30,1095,1840,485,'TX TD — time_domain : tx_time_domain • clk_sample/sr[1]','Two frequency banks + THREE reserved time banks; demand serialization cannot backpressure RF. Bad symbols / underrun abort and drain frame.')
s.node('fmem',1550,1240,280,'freqmem + inline scheduler',['512×32 = two256-bin banks','check bin/meta / reserve time','registered vendor input'],'mem',132)
s.node('ifft',1130,1240,315,'ifft : tx_ifft_engine',['core : tx_xfft_256','256-point unscaled inverse','AXI input32 / output64'],'td',132)
s.node('round',745,1240,285,'Inline output register / scale',['significant25-bit per axis','net divide128; ties away0','saturate Q15 IQ16'],'td',132)
s.node('tmem',360,1240,285,'timemem + inline serializer',['768×32 = three time banks','CP:224..255 then0..255','preamble256×32 ROM'],'mem',132)
s.node('rf',60,1240,205,'RF0 IQ output',['sample_ce demand','IQ16 Q15 / valid','active/start/end/fseq'],'ext',132)
s.edge('fmem','ifft','Q14 complex32','data','l','r');s.edge('ifft','round','signed25×2','data','l','r');s.edge('round','tmem','IQ32','data','l','r');s.edge('tmem','rf','IQ32','data','l','r')
s.edge('t2','fmem','T2 complex32 + bin/type/frame/bad','data','b','t',via=[(160,1082),(1690,1082)],labelat=(1100,1074))
s.text(75,1460,'Launch requires first2 time banks ready. Each frame: preamble256 (no CP), training288, header2×288, data/DMRS slots288.',14)
s.text(75,1490,'sample_ce sets out_valid even for idle zeros; abort emits zero/end/active0, increments abort_count16, drains remaining frame.',14)
s.text(75,1520,'Reset: tx_top br/sr2-flop releases; crossing has own2-flop releases. Status clocks differ; no host status CDC or AD9361 transport.',14)
s.legend(1620);s.save()

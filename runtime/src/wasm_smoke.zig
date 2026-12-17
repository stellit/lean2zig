const rt = @import("lean_rt");

export fn wasm_nat_add(a: u32, b: u32) u32 {
    const na = rt.unsignedToNat(a);
    const nb = rt.unsignedToNat(b);
    const res = rt.natAdd(na, nb);
    const out = rt.uint32OfNat(res);
    rt.dec(na);
    rt.dec(nb);
    rt.dec(res);
    return out;
}

export fn wasm_big_pow_mod(base: u32, exp: u32, mod: u32) u32 {
    const b = rt.unsignedToNat(base);
    const e = rt.unsignedToNat(exp);
    const m = rt.unsignedToNat(mod);
    const r = rt.natPowmod(b, e, m);
    const out = rt.uint32OfNat(r);
    rt.dec(b);
    rt.dec(e);
    rt.dec(m);
    rt.dec(r);
    return out;
}

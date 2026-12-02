#!/usr/bin/env python3
"""SPIKE 6.7-4: mede o mix de categorias de instrução no .text do Game.exe.
Somente leitura da cópia do usuário (não modifica nada).
Uso: python3 spike4_opcodes.py /caminho/Game.exe
"""
import sys, collections
from capstone import Cs, CS_ARCH_X86, CS_MODE_32
from capstone.x86 import X86_INS_INVALID

try:
    import pefile
except ImportError:
    pefile = None

def text_bytes(path):
    if pefile:
        pe = pefile.PE(path, fast_load=True)
        for s in pe.sections:
            if s.Name.rstrip(b"\x00") == b".text":
                return s.get_data(), s.VirtualAddress + pe.OPTIONAL_HEADER.ImageBase
        raise SystemExit("no .text")
    # fallback: heurística de offset (não usar em produção)
    raise SystemExit("instale pefile: pip install pefile")

CATS = {
    "SSE/SSE2 (xmm)": lambda i: any(o.type == 3 for o in i.operands),  # mem/reg xmm heurística
}

def main():
    code, va = text_bytes(sys.argv[1])
    md = Cs(CS_ARCH_X86, CS_MODE_32)
    md.detail = True
    n = collections.Counter()
    total = 0
    for i in md.disasm(code, va):
        total += 1
        mn = i.mnemonic
        if mn.startswith("f") and mn not in ("fwait",):
            n["x87"] += 1
        elif "xmm" in i.op_str:
            n["SSE/SSE2"] += 1
        elif "mm" in i.op_str.split(",")[0].strip() and mn in ("movq","paddb","paddw","paddd","punpcklbw","movd"):
            n["MMX"] += 1
        elif mn in ("call","jmp","ret","push","pop","mov","lea","cmp","test","add","sub","xor","and","or","je","jne","jg","jl","jmp","int3"):
            n["base"] += 1
        elif mn == "invalid":
            n["INVALID"] += 1
        else:
            n["outros"] += 1
    print(f".text: {len(code)} bytes, {total} instruções decodificadas")
    for k, v in n.most_common():
        print(f"  {k:16s} {v:8d}  {100*v/total:5.1f}%")

if __name__ == "__main__":
    main()

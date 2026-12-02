-- SPIKE 6.7-4: decodifica o mix de instruções do .text do Game.exe para estimar
-- cobertura necessária do lifter (x87, SSE, MMX...). Somente leitura da cópia.
-- Requer: pip install capstone  (ou usa 'objdump' como fallback)
local fname = arg[1]
if not fname then io.stderr:write("uso: luajit spike4_opcodes.lua <Game.exe>\n"); os.exit(1) end
print("placeholder — usar objdump -d no shell para o mix de opcodes")

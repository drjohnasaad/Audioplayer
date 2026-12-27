import sys
sels=[l.strip()[len('_objc_msgSend$'):] for l in open(sys.argv[1]) if l.strip().startswith('_objc_msgSend$')]
out=['.section __TEXT,__text,regular,pure_instructions']
for i,s in enumerate(sels):
    out+=[f'.section __TEXT,__objc_methname,cstring_literals', f'Lmn{i}: .asciz "{s}"',
          '.section __DATA,__objc_selrefs,literal_pointers,no_dead_strip','.p2align 3',f'Lsr{i}: .quad Lmn{i}',
          '.section __TEXT,__text,regular,pure_instructions','.p2align 2',
          f'.private_extern "_objc_msgSend${s}"', f'"_objc_msgSend${s}":',
          f'  adrp x1, Lsr{i}@PAGE', f'  ldr x1, [x1, Lsr{i}@PAGEOFF]', '  b _objc_msgSend']
out.append('.subsections_via_symbols')
open(sys.argv[2],'w').write('\n'.join(out)+'\n')
print(len(sels))

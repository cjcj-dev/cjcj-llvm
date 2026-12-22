; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O2 -filetype=obj %s -o - | llvm-objdump -dr --no-show-raw-insn - | FileCheck %s --check-prefix=ELF
; RUN: llc -mtriple=arm64-apple-darwin -O2 %s -o - | FileCheck %s --check-prefix=MACHO
; RUN: llc -mtriple=arm64-apple-ios -code-model=large -O2 %s -o - | FileCheck %s --check-prefix=MACHO

; Compare SP with the watermark, even when its low bit is clear. On ELF
; the poll including RET must fit the 40 bytes reserved by the size model.
; ELF-LABEL: <retpoll>:
; ELF-NEXT: ldr x16, [x28, #0x30]
; ELF-NEXT: cmp sp, x16
; ELF-NEXT: b.ls {{.*}} <retpoll+0x24>
; ELF: R_AARCH64_ADR_GOT_PAGE CJ_MCC_HandleReturnSafepoint
; ELF: adr x16, {{.*}} <retpoll>
; ELF-NEXT: br x9
; ELF-NEXT: ret

; Mach-O also needs the descriptor for this particular function atom.
; MACHO-LABEL: _retpoll:
; MACHO: [[PC:Lcj_return_pc[0-9]+]]:
; MACHO-NEXT: ldr x16, [x28, #48]
; MACHO-NEXT: cmp sp, x16
; MACHO-NEXT: b.ls [[OK:Lcj_return_ok[0-9]+]]
; MACHO: adr x16, [[PC]]
; MACHO-NEXT: adrp x10, .Lmethod_desc.test._retpoll@PAGE
; MACHO-NEXT: add x10, x10, .Lmethod_desc.test._retpoll@PAGEOFF
; MACHO-NEXT: br x9
; MACHO-NEXT: [[OK]]:
; MACHO-NEXT: ret
define ptr addrspace(1) @retpoll(ptr addrspace(1) %obj) gc "cangjie" {
  ret ptr addrspace(1) %obj
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}

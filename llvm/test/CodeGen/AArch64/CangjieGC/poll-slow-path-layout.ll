; RUN: llc --cangjie-pipeline --cj-safepoint-outline=false -O2 -relocation-model=pic -mtriple=aarch64-unknown-linux-gnu -filetype=obj %s -o %t.elf
; RUN: llvm-objdump -dr --no-show-raw-insn --stop-address=0x80 %t.elf | FileCheck %s --check-prefix=SAFEPOINT
; RUN: llvm-objdump -dr --no-show-raw-insn --start-address=0x200000 %t.elf | FileCheck %s --check-prefixes=CHECK,ELF
; RUN: llc --cangjie-pipeline --cj-safepoint-outline=false -O2 -relocation-model=pic -mtriple=arm64-apple-darwin -filetype=obj %s -o %t.macho
; RUN: llvm-objdump -dr --no-show-raw-insn --stop-address=0x80 %t.macho | FileCheck %s --check-prefix=SAFEPOINT
; RUN: llvm-objdump -dr --no-show-raw-insn --start-address=0x200000 %t.macho | FileCheck %s --check-prefixes=CHECK,MACHO
; RUN: llc --cangjie-pipeline --cj-safepoint-outline=false -O2 -mtriple=aarch64-unknown-linux-gnu %s -o - | FileCheck %s --check-prefix=STACKMAP

@CJ_MCC_HandleSafepoint.CJStubGV = internal global void ()* @CJ_MCC_HandleSafepoint

declare token @llvm.cj.gc.statepoint(...)
declare void @CJ_MCC_HandleSafepoint() "gc-safepoint"

; A few MIs expand to over 2 MiB. Put the safepoint at the start and the
; return at the end to force both long-distance references in the old layout.
; SAFEPOINT-LABEL: <{{large_poll|_large_poll|ltmp0}}>:
; SAFEPOINT:      ldr x9, [x28,
; SAFEPOINT-NEXT: tst x9, #0x1
; SAFEPOINT-NEXT: b.eq 0x[[#%x,CONT:]]
; SAFEPOINT-NEXT: adrp x9,
; SAFEPOINT:      ldr x9, [x9
; SAFEPOINT:      [[#%x,CONT-4]]: blr x9
; CHECK:      [[#%x,PC:]]: ldr x16, [x28,
; CHECK-NEXT: cmp sp, x16
; CHECK-NEXT: b.ls 0x[[RESUME:[0-9a-f]+]]
; CHECK-NEXT: adrp x9,
; ELF-NEXT:   R_AARCH64_ADR_GOT_PAGE CJ_MCC_HandleReturnSafepoint
; MACHO-NEXT: ARM64_RELOC_GOT_LOAD_PAGE21 _CJ_MCC_HandleReturnSafepoint
; CHECK-NEXT: ldr x9, [x9]
; ELF-NEXT:   R_AARCH64_LD64_GOT_LO12_NC CJ_MCC_HandleReturnSafepoint
; MACHO-NEXT: ARM64_RELOC_GOT_LOAD_PAGEOFF12 _CJ_MCC_HandleReturnSafepoint
; CHECK-NEXT: adrp x17,
; ELF-NEXT:   R_AARCH64_ADR_PREL_PG_HI21 .text
; MACHO-NEXT: ARM64_RELOC_PAGE21 _large_poll
; CHECK-NEXT: add x17, x17,
; ELF-NEXT:   R_AARCH64_ADD_ABS_LO12_NC .text
; MACHO-NEXT: ARM64_RELOC_PAGEOFF12 _large_poll
; CHECK-NEXT: [[#%x,PC+28]]: adr x16, #-28
; MACHO-NEXT: adrp x10,
; MACHO-NEXT: ARM64_RELOC_PAGE21 .Lmethod_desc.polls._large_poll
; MACHO-NEXT: add x10, x10,
; MACHO-NEXT: ARM64_RELOC_PAGEOFF12 .Lmethod_desc.polls._large_poll
; CHECK-NEXT: br x9
; CHECK-NEXT: [[RESUME]]: ret
; STACKMAP:      [[RETPC:\.Lcj_return_pc[0-9]+]]:
; STACKMAP:      adr x16, [[RETPC]]
; STACKMAP-LABEL: .Lstack_map.large_poll:
; STACKMAP:      .word [[RETPC]]-large_poll
define void @large_poll() gc "cangjie" {
  %poll = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 3, i32 0, void ()* @CJ_MCC_HandleSafepoint, i32 0, i32 0)
  call void asm sideeffect ".space 2097152", ""()
  ret void
}

; Keep the three instructions at each poll site, followed by the normal
; continuation. The two slow paths follow the return.
; CHECK-LABEL: <{{_?}}small_poll>:
; CHECK:      ldr x9, [x28,
; CHECK-NEXT: tst x9, #0x1
; CHECK-NEXT: b.ne 0x[[SAFE:[0-9a-f]+]]
; CHECK:      [[#%x,SMALLPC:]]: ldr x16, [x28,
; CHECK-NEXT: cmp sp, x16
; CHECK-NEXT: b.hi 0x[[SLOW:[0-9a-f]+]]
; CHECK-NEXT: ret
; CHECK-NEXT: [[SAFE]]: adrp x9,
; CHECK:      blr x9
; CHECK-NEXT: b
; CHECK-NEXT: [[SLOW]]: adrp x9,
; CHECK:      ldr x9, [x9]
; CHECK:      adr x17,
; CHECK-NEXT: [[#%x,SMALLPC+44]]: adr x16, #-44
; CHECK:      br x9
define void @small_poll() gc "cangjie" {
  %poll = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 3, i32 0, void ()* @CJ_MCC_HandleSafepoint, i32 0, i32 0)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"polls"}

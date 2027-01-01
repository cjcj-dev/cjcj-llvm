; RUN: llc -mtriple=x86_64-linux-gnux32 -verify-machineinstrs < %s | FileCheck %s
; RUN: llc -mtriple=x86_64-linux-gnux32 -filetype=obj < %s | llvm-readobj -r - | FileCheck %s --check-prefix=RELOC

; x32 uses x86-64 registers but only four bytes per root, both on the stack
; and in the global root table. Neither slot can straddle the end of its array.
@roots = global [2 x ptr addrspace(1)] zeroinitializer #0
declare void @callee(ptr)
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)

define void @keep() gc "cangjie" {
  %a = alloca [2 x ptr addrspace(1)], align 8
  store [2 x ptr addrspace(1)] zeroinitializer, ptr %a
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %a)]
  ret void
}

; CHECK:      leal -8(%rbp), %edi
; CHECK:      .Lstack_map.keep:
; CHECK:      BaseOffset: -4, SlotBits: 0x3[ -4 -8 ]
; CHECK:      .section cjmeta_gcroots
; CHECK-NEXT: .long .LRef.roots+0
; CHECK-NEXT: .long .LRef.roots+4
; RELOC:      .rel{{a?}}cjmeta_gcroots {
; RELOC-NEXT: 0x0 R_X86_64_32
; RELOC-NEXT: 0x4 R_X86_64_32

attributes #0 = { "CJGlobalValue" }

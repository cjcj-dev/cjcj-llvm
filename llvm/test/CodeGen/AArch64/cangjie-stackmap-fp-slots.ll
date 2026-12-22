; RUN: llc -mtriple=aarch64-linux-gnu -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,ELF
; RUN: llc -mtriple=arm64-apple-darwin -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,MACHO

; The runtime adds every slot offset to x29. The four slots sit at sp+0..24, so
; an sp-relative offset would name the saved x29 and x30 instead.
; CHECK-LABEL: {{^_?}}slots:
; CHECK:         sub sp, sp, #112
; CHECK:         add x29, sp, #96
; CHECK-DAG:     stp x0, x1, [sp]
; CHECK-DAG:     stp x2, x3, [sp, #16]
; CHECK-LABEL: stack_map.{{_?}}slots:
; CHECK:         SlotBits: 0xf[ -72 -80 -88 -96 ]

; A frame too large for one immediate. The ELF slot at x29+24 is the padding
; next to the saved x27.
; CHECK-LABEL: stack_map.{{_?}}large:
; ELF:           [ 24 ]{{.*}}[ -65544 -65552 -65560 ]
; MACHO:         [ -65560 -65568 -65576 -65584 ]

; sp moves, so only x29 can be the base.
; CHECK-LABEL: stack_map.{{_?}}dynamic:
; ELF:           [ 24 -8 -16 -24 ]
; MACHO:         [ -24 -32 -40 -48 ]

declare void @callee(ptr)
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)
declare ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token, i32, i32)

define void @slots(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %c, ptr addrspace(1) %d, i64 %n) gc "cangjie" {
  %buf = alloca [64 x i8], align 8
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %buf, i32 0, i32 0) ["gc-live"(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %c, ptr addrspace(1) %d)]
  %a1 = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 0, i32 0)
  %b1 = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 1, i32 1)
  %c1 = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 2, i32 2)
  %d1 = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 3, i32 3)
  store volatile ptr addrspace(1) %a1, ptr %buf
  store volatile ptr addrspace(1) %b1, ptr %buf
  store volatile ptr addrspace(1) %c1, ptr %buf
  store volatile ptr addrspace(1) %d1, ptr %buf
  ret void
}

define void @large(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %c, ptr addrspace(1) %d, i64 %n) gc "cangjie" {
  %buf = alloca [65536 x i8], align 8
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %buf, i32 0, i32 0) ["gc-live"(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %c, ptr addrspace(1) %d)]
  %a1 = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 0, i32 0)
  %b1 = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 1, i32 1)
  %c1 = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 2, i32 2)
  %d1 = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 3, i32 3)
  store volatile ptr addrspace(1) %a1, ptr %buf
  store volatile ptr addrspace(1) %b1, ptr %buf
  store volatile ptr addrspace(1) %c1, ptr %buf
  store volatile ptr addrspace(1) %d1, ptr %buf
  ret void
}

define void @dynamic(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %c, ptr addrspace(1) %d, i64 %n) gc "cangjie" {
  %buf = alloca i8, i64 %n, align 8
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %buf, i32 0, i32 0) ["gc-live"(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %c, ptr addrspace(1) %d)]
  %a1 = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 0, i32 0)
  %b1 = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 1, i32 1)
  %c1 = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 2, i32 2)
  %d1 = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 3, i32 3)
  store volatile ptr addrspace(1) %a1, ptr %buf
  store volatile ptr addrspace(1) %b1, ptr %buf
  store volatile ptr addrspace(1) %c1, ptr %buf
  store volatile ptr addrspace(1) %d1, ptr %buf
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}

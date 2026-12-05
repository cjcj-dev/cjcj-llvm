; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -cangjie-pipeline %s -o - | FileCheck %s

; RUN: llc -mtriple=x86_64-unknown-linux-gnu -cangjie-pipeline -stop-after=cangjie-stack-pointer-inserter %s -o - | FileCheck %s --check-prefix=X86
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -cangjie-pipeline -stop-after=cangjie-stack-pointer-inserter %s -o - | FileCheck %s --check-prefix=ARM

declare void @callee()
declare token @llvm.cj.gc.statepoint(...)

; Inline assembly can manufacture a pointer even with no tracked inputs.
; CHECK: .org .Lmethod_desc.{{.*}}opaque+28, 0
; CHECK-NEXT: .long 1{{$}}
define void @opaque() gc "cangjie" {
  call void asm sideeffect "", ""()
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret void
}

; A folded load has both a register input and a memory input.
; CHECK: .org .Lmethod_desc.{{.*}}folded+28, 0
; CHECK-NEXT: .long 7{{$}}
; X86-LABEL: name: folded
; X86: ADD64rm
; X86: AND64ri8
; X86: STATEPOINT 0,{{.*}} 2, 1, $rbx, csr
define i64 @folded(i8* %out, i64* %delta) gc "cangjie" {
  %i = ptrtoint i8* %out to i64
  %d = load volatile i64, i64* %delta
  %sum = add i64 %i, %d
  %aligned = and i64 %sum, -8
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret i64 %aligned
}

; ARM-LABEL: name: extended
; ARM: ADDXrx
; ARM: STATEPOINT 0,{{.*}} 2, 1, $x19, csr
define i8* @extended(i8* %out, i32 %idx) gc "cangjie" {
  %i = sext i32 %idx to i64
  %p = getelementptr i8, i8* %out, i64 %i
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret i8* %p
}

; Comparing through a tracked base produces only flags.
; CHECK: .org .Lmethod_desc.{{.*}}compare+28, 0
; CHECK-NEXT: .long 3{{$}}
; X86-LABEL: name: compare
; X86: CMP64{{[mr][rm]}}
define i1 @compare(i64* %out, i64 %v) gc "cangjie" {
  %x = load i64, i64* %out
  %cond = icmp eq i64 %x, %v
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret i1 %cond
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"strict"}

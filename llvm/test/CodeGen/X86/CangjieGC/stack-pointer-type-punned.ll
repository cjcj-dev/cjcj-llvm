; RUN: split-file %s %t
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -cangjie-pipeline -stop-after=cangjie-stack-pointer-inserter %t/byte-buffer.ll -o - | FileCheck %s
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -cangjie-pipeline -verify-machineinstrs -run-pass=cangjie-stack-pointer-inserter %t/indirect.mir -o - | FileCheck %s --check-prefix=MIR

;--- byte-buffer.ll

declare void @callee()
declare token @llvm.cj.gc.statepoint(...)

; The second word is used as a pointer even though the IR alloca has byte elements.
; CHECK-LABEL: name: byte_buffer
; CHECK: STATEPOINT 0,{{.*}} 2, 1, 1, 16, %stack.0.buf, 8, csr
define i8* @byte_buffer(i8* %out) gc "cangjie" {
  %buf = alloca [16 x i8], align 8
  %hi = getelementptr [16 x i8], [16 x i8]* %buf, i64 0, i64 8
  %dst = bitcast i8* %hi to i8**
  store volatile i8* %out, i8** %dst
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  %p = load volatile i8*, i8** %dst
  ret i8* %p
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"strict"}

;--- indirect.mir
--- |
  declare void @callee()
  define i8* @slots(i8* %p) gc "cangjie" {
    %a = alloca i8*, align 8
    ret i8* null
  }
...
---
name: slots
tracksRegLiveness: true
stack:
  - { id: 0, name: a, type: default, size: 8, alignment: 8 }
  - { id: 1, type: default, size: 8, alignment: 8 }
body: |
  bb.0:
    liveins: $rdi
    ; A direct FI reload cannot account for uses through the escaped address.
    ; The unnamed default object is a lowering temporary, without an IR alloca.
    MOV64mr %stack.0.a, 1, $noreg, 0, $noreg, $rdi
    MOV64mr %stack.1, 1, $noreg, 0, $noreg, killed $rdi
    $rbx = LEA64r %stack.0.a, 1, $noreg, 0, $noreg
    ; MIR: STATEPOINT 0,{{.*}} 2, 3, $rbx, 1, 8, %stack.0.a, 0, 1, 8, %stack.1, 0, csr_64
    STATEPOINT 0, 0, 0, @callee, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, csr_64
    $rax = MOV64rm killed $rbx, 1, $noreg, 0, $noreg
    $rax = ADD64rm $rax, %stack.1, 1, $noreg, 0, $noreg, implicit-def dead $eflags
    RET 0, $rax
...

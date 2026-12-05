; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: llc -cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -stop-after=cangjie-stack-pointer-inserter %s -o - | FileCheck %s --check-prefix=X86
; RUN: llc -cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -stop-after=cangjie-stack-pointer-inserter %s -o - | FileCheck %s --check-prefix=ARM
; RUN: llc -cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu %s -o - | FileCheck %s --check-prefixes=DESC,X86-FLAGS
; RUN: llc -cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu %s -o - | FileCheck %s --check-prefixes=DESC,ARM-FLAGS

declare void @CJ_MCC_StackCheck()
declare token @llvm.cj.gc.statepoint(...)

; Partial escape analysis can pass a stack-allocated object as an AS1 base.
; The entry stack check needs its ABI location because the GC map is empty.
; X86-LABEL: name: pea_callee
; X86: STATEPOINT 5,{{.*}} 2, 1, $rdi, csr
; ARM-LABEL: name: pea_callee
; ARM: STATEPOINT 5,{{.*}} 2, 1, $x0, csr
; DESC: .org .Lmethod_desc.{{.*}}pea_callee+28, 0
; X86-FLAGS-NEXT: .long 3{{$}}
; ARM-FLAGS-NEXT: .word 3{{$}}
define void @pea_callee(i8 addrspace(1)* %obj) gc "cangjie" {
  %tok = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 5, i32 0, void ()* @CJ_MCC_StackCheck, i32 0, i32 0)
  %byte = load volatile i8, i8 addrspace(1)* %obj
  ret void
}

; The ninth argument is passed in a fixed stack slot on both targets.
; X86-LABEL: name: pea_callee_stacked
; X86: STATEPOINT 5,{{.*}} 2, 1, 1, 8, %fixed-stack.{{[0-9]+}}, 0, csr
; ARM-LABEL: name: pea_callee_stacked
; ARM: STATEPOINT 5,{{.*}} 2, 1, 1, 8, %fixed-stack.{{[0-9]+}}, 0, csr
; DESC: .org .Lmethod_desc.{{.*}}pea_callee_stacked+28, 0
; X86-FLAGS-NEXT: .long 3{{$}}
; ARM-FLAGS-NEXT: .word 3{{$}}
define void @pea_callee_stacked(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e,
                                i64 %f, i64 %g, i64 %h,
                                i8 addrspace(1)* %obj) gc "cangjie" {
  %tok = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 5, i32 0, void ()* @CJ_MCC_StackCheck, i32 0, i32 0)
  %byte = load volatile i8, i8 addrspace(1)* %obj
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"stack_ptr"}

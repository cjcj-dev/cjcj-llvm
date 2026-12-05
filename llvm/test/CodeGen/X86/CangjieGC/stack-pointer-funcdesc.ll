; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: llc -cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu %s -o - | FileCheck %s --check-prefixes=ALL,GROW
; RUN: llc -cangjie-pipeline -mtriple=aarch64-apple-macosx11 %s -o - | FileCheck %s --check-prefixes=ALL,GROW
; RUN: llc -cangjie-pipeline -cj-stack-grow=0 -mtriple=x86_64-unknown-linux-gnu %s -o - | FileCheck %s --check-prefixes=ALL,FIXED
; RUN: llc -cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -stop-after=fixup-statepoint-caller-saved %s -o - | FileCheck %s --check-prefix=FIXUP
; RUN: llc -cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -stop-after=cangjie-stack-pointer-inserter %s -o - | FileCheck %s --check-prefix=MAP

; The inserter runs after fixup. Only the final MI carries the raw out pointer.
; FIXUP-LABEL: name: 'closure$g'
; FIXUP: STATEPOINT 0,{{.*}} 2, 0, csr_64
; MAP-LABEL: name: 'closure$g'
; MAP: STATEPOINT 0,{{.*}} 2, 1, $rbx, csr_64
; MAP-LABEL: name: mut
; MAP: STATEPOINT 0,{{.*}} 2, 2, 1, 8, %stack.{{[0-9]+}}, 0, 1, 8, %stack.{{[0-9]+}}, 0, 2, 0, 2, 1, 1, 0, 2, 0, 2, 0, csr_64

declare void @callee()
declare token @llvm.cj.gc.statepoint(...)
declare i8 addrspace(1)* @llvm.cj.gc.relocate.p1i8(token, i32, i32)

; No statepoint needs a map, even when stack growth is disabled.
; ALL: .org .Lmethod_desc.{{.*}}scalar+{{28|32}}, 0
; ALL-NEXT: .long 3
define i64 @scalar(i64 %v) gc "cangjie" {
  ret i64 %v
}

; The caller-owned return buffer is live across the statepoint.
; ALL: .org .Lmethod_desc.{{.*}}closure$g+{{28|32}}, 0
; GROW-NEXT: .long 7
; FIXED-NEXT: .long 1
define void @"closure$g"(i64* sret(i64) %out) gc "cangjie" {
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  store i64 42, i64* %out
  ret void
}

; A record_mut derived pointer already in the GC map has no duplicate SP entry.
; ALL: .org .Lmethod_desc.{{.*}}mut+{{28|32}}, 0
; GROW-NEXT: .long 7
; FIXED-NEXT: .long 1
define i8 addrspace(1)* @mut(i8 addrspace(1)* %this, i8 addrspace(1)* %base) "record_mut" gc "cangjie" {
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0) [ "gc-live"(i8 addrspace(1)* %base, i8 addrspace(1)* %this) ]
  %reloc = call coldcc i8 addrspace(1)* @llvm.cj.gc.relocate.p1i8(token %tok, i32 0, i32 1)
  ret i8 addrspace(1)* %reloc
}

; A dead pointer argument alone does not set MayHoldStackOutPtr.
; ALL: .org .Lmethod_desc.{{.*}}unused+{{28|32}}, 0
; GROW-NEXT: .long 3
; FIXED-NEXT: .long 1
define void @unused(i8* %p) gc "cangjie" {
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret void
}

; A byval address does not consume an ordinary pointer argument slot.
; ALL: .org .Lmethod_desc.{{.*}}byval+{{28|32}}, 0
; ALL-NEXT: .long 1
define i8* @byval({i64, i64}* byval({i64, i64}) %a, i8* %p) gc "cangjie" {
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret i8* %p
}

; A vector load through a pointer argument cannot be described by a GPR map.
; ALL: .org .Lmethod_desc.{{.*}}vector_load+{{28|32}}, 0
; ALL-NEXT: .long 1
define <2 x i64> @vector_load(<2 x i64>* %p) gc "cangjie" {
  %v = load volatile <2 x i64>, <2 x i64>* %p
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret <2 x i64> %v
}

; Backend return demotion introduces an implicit sret pointer before %p.
; ALL: .org .Lmethod_desc.{{.*}}implicit_sret+{{28|32}}, 0
; ALL-NEXT: .long 1
define [9 x i64] @implicit_sret(i8* %p) gc "cangjie" {
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret [9 x i64] zeroinitializer
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"stack_ptr"}

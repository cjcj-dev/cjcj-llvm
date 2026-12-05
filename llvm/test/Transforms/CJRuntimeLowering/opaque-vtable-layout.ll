; REQUIRES: x86-registered-target
; RUN: split-file %s %t
; RUN: cat %t/ti.ll %t/method.ll | opt -opaque-pointers -passes=cj-runtime-lowering -verify-each -o %t/missing.bc
; RUN: cat %t/ti.ll %t/ext.ll %t/method.ll | opt -opaque-pointers -passes=cj-runtime-lowering -verify-each -o %t/declared.bc
; RUN: opt -opaque-pointers -passes=cj-runtime-lowering -verify-each %t/method.ll -o %t/neither.bc
; RUN: llc -mtriple=x86_64-unknown-linux-gnu %t/missing.bc -o - | FileCheck %s --check-prefix=X64
; RUN: llc -mtriple=x86_64-unknown-linux-gnu %t/declared.bc -o - | FileCheck %s --check-prefix=X64
; RUN: llc -mtriple=x86_64-unknown-linux-gnu %t/neither.bc -o - | FileCheck %s --check-prefix=X64
; RUN: opt -opaque-pointers %t/method.ll -mtriple=i386-unknown-linux-gnu -data-layout=e-p:32:32 -passes=cj-runtime-lowering | llc -o - | FileCheck %s --check-prefix=X32
; RUN: cat %t/ti.ll %t/ext.ll %t/method.ll | opt -opaque-pointers -mtriple=i386-unknown-linux-gnu -data-layout=e-p:32:32 -passes=cj-runtime-lowering | llc -o - | FileCheck %s --check-prefix=X32

; Check the target byte offsets on both sides of UpdateVMT.
; X64-LABEL: method:
; X64: movq 72(
; X64: callq {{.*}}CJ_MCC_UpdateVMT
; X64: movq 32(
; X32-LABEL: method:
; X32: movl 44(
; X32: calll {{.*}}CJ_MCC_UpdateVMT
; X32: movl 20(

;--- method.ll
declare ptr @llvm.cj.get.vtable.func(ptr, i64, i64, ptr)

define ptr @method(ptr %ti, ptr %iface) {
  %fn = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 1, i64 2, ptr %iface)
  ret ptr %fn
}

;--- ti.ll
%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }
@ti = external global %TypeInfo

;--- ext.ll
%ExtensionDef = type { i32, i8, i8, i16, ptr, ptr, ptr, ptr }
@ext = external global %ExtensionDef

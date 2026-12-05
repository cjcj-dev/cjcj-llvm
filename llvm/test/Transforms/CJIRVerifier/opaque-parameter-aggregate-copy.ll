; RUN: opt -opaque-pointers -passes=cj-ir-verifier -disable-output %s
; RUN: opt -opaque-pointers '-passes=default<O2>' --cangjie-pipeline --only-verify-out -S %s | FileCheck %s
; RUN: opt -opaque-pointers '-passes=function(memcpyopt),cj-ir-verifier' -S %s | FileCheck %s --check-prefix=FOLD
; RUN: sed 's/"%record.String"/"Other"/g' %s > %t.wrong
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t.wrong 2>&1 | FileCheck %s --check-prefix=REJECT
; RUN: not --crash opt -opaque-pointers '-passes=default<O2>' --cangjie-pipeline --only-verify-out -disable-output %t.wrong 2>&1 | FileCheck %s --check-prefix=REJECT
; RUN: sed 's/"cj-agg-type"="%record.String"//g' %s > %t.missing
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t.missing 2>&1 | FileCheck %s --check-prefix=REJECT
; RUN: not --crash opt -opaque-pointers '-passes=default<O2>' --cangjie-pipeline --only-verify-out -disable-output %t.missing 2>&1 | FileCheck %s --check-prefix=REJECT
; RUN: sed 's/"%record.String"/"Incomplete"/g' %s > %t.opaque
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t.opaque 2>&1 | FileCheck %s --check-prefix=REJECT
; RUN: sed 's/"record.String"/"Other"/g' %s > %t.field
; RUN: not --crash opt -opaque-pointers '-passes=function(memcpyopt),cj-ir-verifier' -disable-output %t.field 2>&1 | FileCheck %s --check-prefix=FIELD
; FIELD: Bare memcpy/memmove of reference payload must use
; FIELD: in function copy_string_field
; CHECK-LABEL: define {{.*}}@copy_string(
; CHECK: call void @llvm.memcpy.p0.p0.i64({{.*}}%src, i64 16, i1 false)
; FOLD-LABEL: define void @copy_string_field(
; FOLD: call void @llvm.memcpy.p0.p0.i64(ptr align 8 %field, ptr align 8 %src, i64 16, i1 false)
; REJECT: Bare memcpy/memmove of reference payload must use
; REJECT: in function copy_string{{$}}

target triple = "x86_64-unknown-linux-gnu"
target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"
%record.String = type { ptr addrspace(1), i32, i32 }
%Incomplete = type opaque
%Other = type { i64, ptr addrspace(1) }
%Outer = type { i64, %record.String }
@other_layout = external global %Other

define void @copy_string(ptr noalias readonly nocapture "cj-agg-type"="%record.String" %src) gc "cangjie" {
  %dst = alloca %record.String, align 8
  call void @llvm.cj.memset(ptr %dst, i8 0, i64 16, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %src, i64 16, i1 false)
  call void @consume(ptr %dst)
  ret void
}

define void @copy_string_field(ptr noalias readonly nocapture "cj-agg-type"="record.String" %src) gc "cangjie" {
  %dst = alloca %Outer, align 8
  call void @llvm.cj.memset(ptr %dst, i8 0, i64 24, i1 false)
  %field = getelementptr %Outer, ptr %dst, i32 0, i32 1
  %value = load %record.String, ptr %src, align 8
  store %record.String %value, ptr %field, align 8
  call void @consume(ptr %dst)
  ret void
}

declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare void @consume(ptr)

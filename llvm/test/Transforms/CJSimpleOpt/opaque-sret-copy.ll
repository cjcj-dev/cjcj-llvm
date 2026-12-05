; RUN: opt -opaque-pointers -passes=cj-simple-opt -verify-each -S %s | FileCheck %s

%Pair = type { i64, i64 }
declare void @make(ptr sret(%Pair))
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)

define i64 @copy_prefix() {
; CHECK-LABEL: @copy_prefix(
; CHECK: call void @make(ptr sret(%Pair) %tmp)
  %tmp = alloca %Pair, align 8
  %dst = alloca i64, align 8
  call void @make(ptr sret(%Pair) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %tmp, i64 8, i1 false)
  %value = load i64, ptr %dst
  ret i64 %value
}

define i64 @copy_pair() {
; CHECK-LABEL: @copy_pair(
; CHECK: call void @make(ptr sret(%Pair) %dst)
  %tmp = alloca %Pair, align 8
  %dst = alloca %Pair, align 8
  call void @make(ptr sret(%Pair) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %tmp, i64 16, i1 false)
  %value = load i64, ptr %dst
  ret i64 %value
}

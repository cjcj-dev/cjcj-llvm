; RUN: opt -opaque-pointers -passes='cj-ir-verifier,cj-barrier-opt,cj-rewrite-statepoint,verify' -S %s | FileCheck %s --check-prefixes=CHECK,INTRINSIC
; RUN: opt -opaque-pointers -passes='cj-ir-verifier,cj-runtime-lowering,cj-barrier-opt,cj-rewrite-statepoint,verify' -S %s | FileCheck %s --check-prefixes=CHECK,RUNTIME

target datalayout = "e-p:64:64-p1:64:64"
%Payload = type { ptr addrspace(1), i64 }

declare void @safepoint()
declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare void @llvm.cj.maybe.local.write.struct.p0.i64(ptr addrspace(1), ptr addrspace(1), ptr, i64)

; The copy reads a reference from the stack after the safepoint, and its
; destination is derived from a managed owner that must be relocated.
; CHECK-LABEL: define void @write_after_safepoint(
; CHECK: call token (...) @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}"struct-live"({{.*}}%src{{[,)]}}
; CHECK: [[OWNER:%[^ ]+]] = call coldcc ptr addrspace(1) @llvm.cj.gc.relocate
; CHECK: [[DST:%[^ ]+]] = getelementptr i8, ptr addrspace(1) [[OWNER]], i64 16
; INTRINSIC: call void @llvm.cj.maybe.local.write.struct.p0.i64(ptr addrspace(1) [[OWNER]], ptr addrspace(1) [[DST]], ptr %src, i64 16)
; RUNTIME: call void @CJ_MCC_MaybeLocalWriteStruct(ptr addrspace(1) [[OWNER]], ptr addrspace(1) [[DST]], i64 16, ptr addrspace(1)
; CHECK-NOT: @llvm.cj.gc.statepoint
; CHECK: ret void
define void @write_after_safepoint(ptr addrspace(1) %owner, ptr addrspace(1) %value) gc "cangjie" {
  %src = alloca %Payload, align 8
  call void @llvm.cj.memset(ptr %src, i8 0, i64 16, i1 false)
  store ptr addrspace(1) %value, ptr %src, align 8
  %dst = getelementptr i8, ptr addrspace(1) %owner, i64 16
  call void @safepoint()
  call void @llvm.cj.maybe.local.write.struct.p0.i64(ptr addrspace(1) %owner, ptr addrspace(1) %dst, ptr %src, i64 16), !AggType !0
  ret void
}

!0 = !{%Payload undef}

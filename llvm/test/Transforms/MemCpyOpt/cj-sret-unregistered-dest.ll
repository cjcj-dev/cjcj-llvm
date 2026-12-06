; RUN: opt -passes=memcpyopt -S < %s | FileCheck %s

; In a Cangjie GC function a ref-bearing sret result must stay in a slot that
; CJRewriteStatepoint registers. Forwarding it onto a sub-object GEP would
; leave the GC pointer unregistered, so the call slot optimization must bail.
; Ref-free sret results keep the optimization.

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"

%Ref = type { ptr addrspace(1), i64 }
%RefOuter = type { i64, %Ref }
%Prim = type { i64, i64 }
%PrimOuter = type { i64, %Prim }

declare void @make.ref(ptr noalias nocapture sret(%Ref))
declare void @make.prim(ptr noalias nocapture sret(%Prim))
declare void @use(ptr nocapture)
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg)

define void @ref_sret_not_forwarded() gc "cangjie" {
; CHECK-LABEL: @ref_sret_not_forwarded(
; CHECK: [[TMP:%.*]] = alloca %Ref, align 8
; CHECK: call void @make.ref(ptr noalias sret(%Ref) [[TMP]])
; CHECK: call void @llvm.memcpy.p0.p0.i64(ptr align 8 {{%.*}}, ptr align 8 [[TMP]], i64 16, i1 false)
entry:
  %dest = alloca %RefOuter, align 8
  %tmp = alloca %Ref, align 8
  %gep = getelementptr inbounds %RefOuter, ptr %dest, i64 0, i32 1
  call void @make.ref(ptr noalias sret(%Ref) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %gep, ptr align 8 %tmp, i64 16, i1 false)
  call void @use(ptr %dest)
  ret void
}

define void @prim_sret_forwarded() gc "cangjie" {
; CHECK-LABEL: @prim_sret_forwarded(
; CHECK: [[GEP:%.*]] = getelementptr inbounds %PrimOuter, ptr {{%.*}}, i64 0, i32 1
; CHECK: call void @make.prim(ptr noalias sret(%Prim) [[GEP]])
; CHECK-NOT: call void @llvm.memcpy
; CHECK: ret void
entry:
  %dest = alloca %PrimOuter, align 8
  %tmp = alloca %Prim, align 8
  %gep = getelementptr inbounds %PrimOuter, ptr %dest, i64 0, i32 1
  call void @make.prim(ptr noalias sret(%Prim) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %gep, ptr align 8 %tmp, i64 16, i1 false)
  call void @use(ptr %dest)
  ret void
}

; A registered destination (entry alloca of the exact sret type) is still fine.
define void @ref_sret_registered_forwarded() gc "cangjie" {
; CHECK-LABEL: @ref_sret_registered_forwarded(
; CHECK: [[DEST:%.*]] = alloca %Ref
; CHECK: call void @make.ref(ptr noalias sret(%Ref) [[DEST]])
; CHECK-NOT: call void @llvm.memcpy
; CHECK: ret void
entry:
  %dest = alloca %Ref, align 8
  %tmp = alloca %Ref, align 8
  call void @make.ref(ptr noalias sret(%Ref) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %dest, ptr align 8 %tmp, i64 16, i1 false)
  call void @use(ptr %dest)
  ret void
}

; RUN: opt -opaque-pointers -passes=cj-simple-opt -verify-each -S %s | FileCheck %s

; A callee sret holding a managed reference may only be forwarded into a slot
; CJRewriteStatepoint registers: offset 0 of an entry-block alloca of the same
; type, or of a noalias non-byval sret argument of a non-wrapper GC function.
%Ref = type { ptr addrspace(1), i64 }
%Outer = type { i64, %Ref }
%Plain = type { i64, i64 }
%OuterPlain = type { i64, %Plain }

declare void @make_ref(ptr sret(%Ref))
declare void @make_plain(ptr sret(%Plain))
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)

define void @ref_field(ptr sret(%Outer) %out) gc "cangjie" {
; CHECK-LABEL: @ref_field(
; CHECK: %tmp = alloca %Ref
; CHECK: call void @make_ref(ptr sret(%Ref) %tmp)
; CHECK: call void @llvm.memcpy
  %tmp = alloca %Ref, align 8
  %field = getelementptr inbounds %Outer, ptr %out, i64 0, i32 1
  call void @make_ref(ptr sret(%Ref) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %field, ptr %tmp, i64 16, i1 false)
  ret void
}

define void @plain_field(ptr sret(%OuterPlain) %out) gc "cangjie" {
; CHECK-LABEL: @plain_field(
; CHECK: %field = getelementptr inbounds %OuterPlain, ptr %out, i64 0, i32 1
; CHECK-NEXT: call void @make_plain(ptr sret(%Plain) %field)
  %tmp = alloca %Plain, align 8
  %field = getelementptr inbounds %OuterPlain, ptr %out, i64 0, i32 1
  call void @make_plain(ptr sret(%Plain) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %field, ptr %tmp, i64 16, i1 false)
  ret void
}

; A non-zero-offset field of an alloca is not a registered sret root either.
define void @ref_alloca_field() gc "cangjie" {
; CHECK-LABEL: @ref_alloca_field(
; CHECK: call void @make_ref(ptr sret(%Ref) %tmp)
; CHECK: call void @llvm.memcpy
  %tmp = alloca %Ref, align 8
  %dst = alloca %Outer, align 8
  %field = getelementptr inbounds %Outer, ptr %dst, i64 0, i32 1
  call void @make_ref(ptr sret(%Ref) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %field, ptr %tmp, i64 16, i1 false)
  ret void
}

; Whole entry-block alloca of the same type at offset 0: forwarded.
define void @ref_alloca_whole() gc "cangjie" {
; CHECK-LABEL: @ref_alloca_whole(
; CHECK: call void @make_ref(ptr sret(%Ref) %dst)
; CHECK: call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %dst, i64 16, i1 false)
  %tmp = alloca %Ref, align 8
  %dst = alloca %Ref, align 8
  call void @make_ref(ptr sret(%Ref) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %tmp, i64 16, i1 false)
  ret void
}

; noalias sret argument of a Cangjie GC function: forwarded.
define void @ref_arg_noalias_sret(ptr noalias sret(%Ref) %out) gc "cangjie" {
; CHECK-LABEL: @ref_arg_noalias_sret(
; CHECK: call void @make_ref(ptr sret(%Ref) %out)
; CHECK: call void @llvm.memcpy.p0.p0.i64(ptr %out, ptr %out, i64 16, i1 false)
  %tmp = alloca %Ref, align 8
  call void @make_ref(ptr sret(%Ref) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %out, ptr %tmp, i64 16, i1 false)
  ret void
}

; sret argument without noalias: not a registered root.
define void @ref_arg_may_alias(ptr sret(%Ref) %out) gc "cangjie" {
; CHECK-LABEL: @ref_arg_may_alias(
; CHECK: call void @make_ref(ptr sret(%Ref) %tmp)
; CHECK: call void @llvm.memcpy
  %tmp = alloca %Ref, align 8
  call void @make_ref(ptr sret(%Ref) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %out, ptr %tmp, i64 16, i1 false)
  ret void
}

; byval argument: not a registered root.
define void @ref_arg_byval(ptr byval(%Ref) %out) gc "cangjie" {
; CHECK-LABEL: @ref_arg_byval(
; CHECK: call void @make_ref(ptr sret(%Ref) %tmp)
; CHECK: call void @llvm.memcpy
  %tmp = alloca %Ref, align 8
  call void @make_ref(ptr sret(%Ref) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %out, ptr %tmp, i64 16, i1 false)
  ret void
}

; noalias sret argument of a C wrapper: not a registered root.
define void @ref_arg_cfunc(ptr noalias sret(%Ref) %out) #0 gc "cangjie" {
; CHECK-LABEL: @ref_arg_cfunc(
; CHECK: call void @make_ref(ptr sret(%Ref) %tmp)
; CHECK: call void @llvm.memcpy
  %tmp = alloca %Ref, align 8
  call void @make_ref(ptr sret(%Ref) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %out, ptr %tmp, i64 16, i1 false)
  ret void
}

; Ref-free results keep forwarding into a plain argument.
define void @plain_arg_may_alias(ptr sret(%Plain) %out) gc "cangjie" {
; CHECK-LABEL: @plain_arg_may_alias(
; CHECK: call void @make_plain(ptr sret(%Plain) %out)
; CHECK: call void @llvm.memcpy.p0.p0.i64(ptr %out, ptr %out, i64 16, i1 false)
  %tmp = alloca %Plain, align 8
  call void @make_plain(ptr sret(%Plain) %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %out, ptr %tmp, i64 16, i1 false)
  ret void
}

attributes #0 = { "cfunc" }

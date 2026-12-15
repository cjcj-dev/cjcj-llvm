; RUN: llvm-as --opaque-pointers %s -o %t.bc
; RUN: llvm-dis --opaque-pointers %t.bc -o - | FileCheck %s --check-prefix=ROUNDTRIP
; RUN: opt --opaque-pointers --cangjie-pipeline -passes='cj-specific-opt,cj-ir-verifier' -S %t.bc -o %t.opt.ll
; RUN: FileCheck %s --check-prefix=POSTOPT < %t.opt.ll
; RUN: llc --opaque-pointers --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -print-after=cj-barrier-lowering -print-module-scope -o /dev/null %t.opt.ll 2>&1 | FileCheck %s --check-prefix=LOWER
;
; Verify W04 + W10 + W05:
; 1. Named and literal StructTypes carried in !AggType, !RelatedType, and
;    !cj.param.layouts survive bitcode round-trip via ConstantAsMetadata with
;    ZERO 0_for_keeping_some_types function.
; 2. @llvm.used survives CJSpecificOpt intact (W05).
; 3. CJBarrierLowering resolves both named and literal !AggType metadata to
;    exact GC bitmaps (and content-addressed .cj.bitmap.<hex> for >=64 slots).

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%NamedLayout = type { ptr addrspace(1) }
%ObjLayout.MetaOnly = type { ptr addrspace(1), i64 }
%BigRecord = type { ptr addrspace(1), [64 x i64] }
%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }

@used_meta = internal global i32 42
@llvm.used = appending global [1 x ptr] [ptr @used_meta], section "llvm.metadata"
@meta_only.ti = external global %TypeInfo, !RelatedType !1

; ROUNDTRIP-DAG: %NamedLayout = type { ptr addrspace(1) }
; ROUNDTRIP-DAG: %ObjLayout.MetaOnly = type { ptr addrspace(1), i64 }
; ROUNDTRIP-DAG: %BigRecord = type { ptr addrspace(1), [64 x i64] }
; ROUNDTRIP-NOT: 0_for_keeping_some_types
; ROUNDTRIP: @meta_only.ti = external global %TypeInfo, !RelatedType !0
; ROUNDTRIP: define void @use_named_and_literal(ptr %p, ptr %p_named, ptr addrspace(1) %base, ptr addrspace(1) %dst, ptr %big) gc "cangjie" !cj.param.layouts !1
; ROUNDTRIP: !0 = !{%ObjLayout.MetaOnly undef}
; ROUNDTRIP: !1 = !{i32 0, { i64, ptr addrspace(1) } undef}
; ROUNDTRIP: !2 = !{%NamedLayout undef}
; ROUNDTRIP: !3 = !{{[{]}}{ i64, ptr addrspace(1) } undef}
; ROUNDTRIP: !4 = !{%BigRecord undef}

; POSTOPT: @llvm.used = appending global [1 x ptr] [ptr @used_meta]

; LOWER: @.cj.bitmap.010000000000000000 = linkonce_odr hidden global
; LOWER-LABEL: define void @use_named_and_literal(
; LOWER: call void @CJ_MCC_WriteStructField({{.*}}, i64 8, ptr inttoptr (i64 -9223372036854775807 to ptr))
; LOWER: call void @CJ_MCC_WriteStructField({{.*}}, i64 16, ptr inttoptr (i64 -9223372036854775806 to ptr))
; LOWER: call void @CJ_MCC_WriteStructField({{.*}}, i64 520, ptr @.cj.bitmap.010000000000000000)
define void @use_named_and_literal(ptr %p, ptr %p_named, ptr addrspace(1) %base, ptr addrspace(1) %dst, ptr %big) gc "cangjie" !cj.param.layouts !2 {
entry:
  call void @llvm.cj.gcwrite.struct.p0(ptr addrspace(1) %base, ptr addrspace(1) %dst, ptr %p_named, i64 8), !AggType !0
  call void @llvm.cj.gcwrite.struct.p0(ptr addrspace(1) %base, ptr addrspace(1) %dst, ptr %p, i64 16), !AggType !3
  call void @llvm.cj.gcwrite.struct.p0(ptr addrspace(1) %base, ptr addrspace(1) %dst, ptr %big, i64 520), !AggType !4
  ret void
}

declare void @llvm.cj.gcwrite.struct.p0(ptr addrspace(1), ptr addrspace(1), ptr, i64)

!0 = !{%NamedLayout undef}
!1 = !{%ObjLayout.MetaOnly undef}
!2 = !{i32 0, { i64, ptr addrspace(1) } undef}
!3 = !{{ i64, ptr addrspace(1) } undef}
!4 = !{%BigRecord undef}

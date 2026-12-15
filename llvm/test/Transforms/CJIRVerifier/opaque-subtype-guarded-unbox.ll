; RUN: split-file %s %t
; RUN: opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/valid-subtype-unbox.ll
; RUN: opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/valid-phi-guard.ll
; RUN: opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/valid-inverted-guard.ll
; RUN: opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/valid-guarded-noref-memcpy.ll
; RUN: opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/valid-lowered-and-dst-memcpy.ll
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/invalid-unguarded.ll 2>&1 | FileCheck %s --check-prefixes=UNGUARDED,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/invalid-wrong-agg.ll 2>&1 | FileCheck %s --check-prefixes=WRONGAGG,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/invalid-false-branch.ll 2>&1 | FileCheck %s --check-prefixes=FALSEBR,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/invalid-negative-offset.ll 2>&1 | FileCheck %s --check-prefixes=NEGOFF,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/invalid-guarded-ref-memcpy.ll 2>&1 | FileCheck %s --check-prefixes=REFMEMCPY,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/invalid-unguarded-memcpy.ll 2>&1 | FileCheck %s --check-prefixes=UNGUARDEDCPY,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/invalid-tupletype-nonnull-ti.ll 2>&1 | FileCheck %s --check-prefixes=NONNULLTI,ABORT

; UNGUARDED: Struct barrier AggType disagrees with operand layout.
; UNGUARDED: in function unguarded_unbox
; WRONGAGG: Struct barrier AggType disagrees with operand layout.
; WRONGAGG: in function wrong_agg_unbox
; FALSEBR: Struct barrier AggType disagrees with operand layout.
; FALSEBR: in function false_branch_unbox
; NEGOFF: Struct barrier AggType disagrees with operand layout.
; NEGOFF: in function neg_offset_unbox
; REFMEMCPY: Bare memcpy/memmove of reference payload must use
; REFMEMCPY: in function guarded_ref_memcpy
; UNGUARDEDCPY: Bare memcpy/memmove has an invalid known allocation payload range or size.
; UNGUARDEDCPY: in function unguarded_oversized_memcpy
; NONNULLTI: Bare memcpy/memmove has an invalid known allocation payload range or size.
; NONNULLTI: in function tupletype_nonnull_ti
; ABORT: LLVM ERROR: Broken function found, compilation aborted

;--- valid-subtype-unbox.ll
target datalayout = "e-p:64:64-p1:64:64"
%String = type { ptr addrspace(1), i64 }
%Array = type { ptr addrspace(1), i64, i64 }
@str_layout = external global %String
@arr_layout = external global %Array
@String.ti = external global i8, !RelatedType !0
@Array.ti = external global i8, !RelatedType !1

define void @subtype_guarded_unbox() gc "cangjie" {
entry:
  %tmp = alloca %Array, align 8
  call void @llvm.cj.memset(ptr %tmp, i8 0, i64 24, i1 false)
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @String.ti, i32 16)
  %ti = load ptr, ptr addrspace(1) %obj, align 8
  %cond = call i1 @llvm.cj.is.subtype(ptr %ti, ptr @Array.ti)
  br i1 %cond, label %then, label %else

then:
  %payload = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  call void @llvm.cj.gcread.struct.i64(ptr %tmp, ptr addrspace(1) %obj, ptr addrspace(1) %payload, i64 24), !AggType !1
  ret void

else:
  ret void
}

declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare i1 @llvm.cj.is.subtype(ptr, ptr)
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)
!0 = !{%String undef}
!1 = !{%Array undef}

;--- valid-phi-guard.ll
target datalayout = "e-p:64:64-p1:64:64"
%String = type { ptr addrspace(1), i64 }
%Array = type { ptr addrspace(1), i64, i64 }
@str_layout = external global %String
@arr_layout = external global %Array
@String.ti = external global i8, !RelatedType !0
@Array.ti = external global i8, !RelatedType !1

define void @phi_guarded_unbox(i1 %is_tuple) gc "cangjie" {
entry:
  %tmp = alloca %Array, align 8
  call void @llvm.cj.memset(ptr %tmp, i8 0, i64 24, i1 false)
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @String.ti, i32 16)
  %ti = load ptr, ptr addrspace(1) %obj, align 8
  br i1 %is_tuple, label %tuple_bb, label %non_tuple_bb

tuple_bb:
  %t_res = call i1 @llvm.cj.is.tupletype.of(ptr addrspace(1) %obj, ptr null, ptr @Array.ti)
  br label %join

non_tuple_bb:
  %s_res = call i1 @llvm.cj.is.subtype(ptr %ti, ptr @Array.ti)
  br label %join

join:
  %cond = phi i1 [ %t_res, %tuple_bb ], [ %s_res, %non_tuple_bb ]
  br i1 %cond, label %then, label %else

then:
  %payload = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  call void @llvm.cj.gcread.struct.i64(ptr %tmp, ptr addrspace(1) %obj, ptr addrspace(1) %payload, i64 24), !AggType !1
  ret void

else:
  ret void
}

declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare i1 @llvm.cj.is.subtype(ptr, ptr)
declare i1 @llvm.cj.is.tupletype.of(ptr addrspace(1), ptr, ptr)
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)
!0 = !{%String undef}
!1 = !{%Array undef}

;--- valid-inverted-guard.ll
target datalayout = "e-p:64:64-p1:64:64"
%String = type { ptr addrspace(1), i64 }
%Array = type { ptr addrspace(1), i64, i64 }
@str_layout = external global %String
@arr_layout = external global %Array
@String.ti = external global i8, !RelatedType !0
@Array.ti = external global i8, !RelatedType !1

define void @inverted_guarded_unbox() gc "cangjie" {
entry:
  %tmp = alloca %Array, align 8
  call void @llvm.cj.memset(ptr %tmp, i8 0, i64 24, i1 false)
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @String.ti, i32 16)
  %ti = load ptr, ptr addrspace(1) %obj, align 8
  %sub = call i1 @llvm.cj.is.subtype(ptr %ti, ptr @Array.ti)
  %not_sub = xor i1 %sub, true
  br i1 %not_sub, label %else, label %then

then:
  %payload = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  call void @llvm.cj.gcread.struct.i64(ptr %tmp, ptr addrspace(1) %obj, ptr addrspace(1) %payload, i64 24), !AggType !1
  ret void

else:
  ret void
}

declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare i1 @llvm.cj.is.subtype(ptr, ptr)
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)
!0 = !{%String undef}
!1 = !{%Array undef}

;--- valid-guarded-noref-memcpy.ll
target datalayout = "e-p:64:64-p1:64:64"
%String = type { ptr addrspace(1), i64 }
%Plain24 = type { i64, i64, i64 }
%Plain16 = type { i64, i64 }
@str_layout = external global %String
@p24_layout = external global %Plain24
@p16_layout = external global %Plain16
@String.ti = external global i8, !RelatedType !0
@Plain24.ti = external global i8, !RelatedType !1
@Plain16.ti = external global i8, !RelatedType !2

define void @guarded_noref_memcpy() gc "cangjie" {
entry:
  %dst24 = alloca %Plain24, align 8
  %dst16 = alloca %Plain16, align 8
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @String.ti, i32 16)
  %ti = load ptr, ptr addrspace(1) %obj, align 8
  %c24 = call i1 @llvm.cj.is.subtype(ptr %ti, ptr @Plain24.ti)
  br i1 %c24, label %then24, label %check16

then24:
  %p24 = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  call void @llvm.memcpy.p0.p1.i64(ptr %dst24, ptr addrspace(1) %p24, i64 24, i1 false)
  ret void

check16:
  %c16 = icmp eq ptr %ti, @Plain16.ti
  br i1 %c16, label %then16, label %else

then16:
  %p16 = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  call void @llvm.memcpy.p0.p1.i64(ptr %dst16, ptr addrspace(1) %p16, i64 16, i1 false)
  ret void

else:
  ret void
}

declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare i1 @llvm.cj.is.subtype(ptr, ptr)
declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
!0 = !{%String undef}
!1 = !{%Plain24 undef}
!2 = !{%Plain16 undef}

;--- invalid-unguarded.ll
target datalayout = "e-p:64:64-p1:64:64"
%String = type { ptr addrspace(1), i64 }
%Array = type { ptr addrspace(1), i64, i64 }
@str_layout = external global %String
@arr_layout = external global %Array
@String.ti = external global i8, !RelatedType !0
@Array.ti = external global i8, !RelatedType !1

define void @unguarded_unbox() gc "cangjie" {
entry:
  %tmp = alloca %Array, align 8
  call void @llvm.cj.memset(ptr %tmp, i8 0, i64 24, i1 false)
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @String.ti, i32 16)
  %payload = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  call void @llvm.cj.gcread.struct.i64(ptr %tmp, ptr addrspace(1) %obj, ptr addrspace(1) %payload, i64 24), !AggType !1
  ret void
}

declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)
!0 = !{%String undef}
!1 = !{%Array undef}

;--- invalid-wrong-agg.ll
target datalayout = "e-p:64:64-p1:64:64"
%String = type { ptr addrspace(1), i64 }
%Array = type { ptr addrspace(1), i64, i64 }
%Other = type { i64, ptr addrspace(1), i64 }
@str_layout = external global %String
@arr_layout = external global %Array
@oth_layout = external global %Other
@String.ti = external global i8, !RelatedType !0
@Array.ti = external global i8, !RelatedType !1

define void @wrong_agg_unbox() gc "cangjie" {
entry:
  %tmp = alloca %Other, align 8
  call void @llvm.cj.memset(ptr %tmp, i8 0, i64 24, i1 false)
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @String.ti, i32 16)
  %ti = load ptr, ptr addrspace(1) %obj, align 8
  %cond = call i1 @llvm.cj.is.subtype(ptr %ti, ptr @Array.ti)
  br i1 %cond, label %then, label %else

then:
  %payload = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  call void @llvm.cj.gcread.struct.i64(ptr %tmp, ptr addrspace(1) %obj, ptr addrspace(1) %payload, i64 24), !AggType !2
  ret void

else:
  ret void
}

declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare i1 @llvm.cj.is.subtype(ptr, ptr)
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)
!0 = !{%String undef}
!1 = !{%Array undef}
!2 = !{%Other undef}

;--- invalid-false-branch.ll
target datalayout = "e-p:64:64-p1:64:64"
%String = type { ptr addrspace(1), i64 }
%Array = type { ptr addrspace(1), i64, i64 }
@str_layout = external global %String
@arr_layout = external global %Array
@String.ti = external global i8, !RelatedType !0
@Array.ti = external global i8, !RelatedType !1

define void @false_branch_unbox() gc "cangjie" {
entry:
  %tmp = alloca %Array, align 8
  call void @llvm.cj.memset(ptr %tmp, i8 0, i64 24, i1 false)
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @String.ti, i32 16)
  %ti = load ptr, ptr addrspace(1) %obj, align 8
  %cond = call i1 @llvm.cj.is.subtype(ptr %ti, ptr @Array.ti)
  br i1 %cond, label %then, label %else

then:
  ret void

else:
  %payload = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  call void @llvm.cj.gcread.struct.i64(ptr %tmp, ptr addrspace(1) %obj, ptr addrspace(1) %payload, i64 24), !AggType !1
  ret void
}

declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare i1 @llvm.cj.is.subtype(ptr, ptr)
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)
!0 = !{%String undef}
!1 = !{%Array undef}

;--- invalid-negative-offset.ll
target datalayout = "e-p:64:64-p1:64:64"
%String = type { ptr addrspace(1), i64 }
%Array = type { ptr addrspace(1), i64, i64 }
@str_layout = external global %String
@arr_layout = external global %Array
@String.ti = external global i8, !RelatedType !0
@Array.ti = external global i8, !RelatedType !1

define void @neg_offset_unbox() gc "cangjie" {
entry:
  %tmp = alloca %Array, align 8
  call void @llvm.cj.memset(ptr %tmp, i8 0, i64 24, i1 false)
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @String.ti, i32 16)
  %ti = load ptr, ptr addrspace(1) %obj, align 8
  %cond = call i1 @llvm.cj.is.subtype(ptr %ti, ptr @Array.ti)
  br i1 %cond, label %then, label %else

then:
  %bad = getelementptr i8, ptr addrspace(1) %obj, i64 4
  call void @llvm.cj.gcread.struct.i64(ptr %tmp, ptr addrspace(1) %obj, ptr addrspace(1) %bad, i64 24), !AggType !1
  ret void

else:
  ret void
}

declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare i1 @llvm.cj.is.subtype(ptr, ptr)
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)
!0 = !{%String undef}
!1 = !{%Array undef}

;--- invalid-guarded-ref-memcpy.ll
target datalayout = "e-p:64:64-p1:64:64"
%String = type { ptr addrspace(1), i64 }
%Array = type { ptr addrspace(1), i64, i64 }
@str_layout = external global %String
@arr_layout = external global %Array
@String.ti = external global i8, !RelatedType !0
@Array.ti = external global i8, !RelatedType !1

define void @guarded_ref_memcpy() gc "cangjie" {
entry:
  %dst = alloca %Array, align 8
  call void @llvm.cj.memset(ptr %dst, i8 0, i64 24, i1 false)
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @String.ti, i32 16)
  %ti = load ptr, ptr addrspace(1) %obj, align 8
  %cond = call i1 @llvm.cj.is.subtype(ptr %ti, ptr @Array.ti)
  br i1 %cond, label %then, label %else

then:
  %payload = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  call void @llvm.memcpy.p0.p1.i64(ptr %dst, ptr addrspace(1) %payload, i64 24, i1 false)
  ret void

else:
  ret void
}

declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare i1 @llvm.cj.is.subtype(ptr, ptr)
declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
!0 = !{%String undef}
!1 = !{%Array undef}

;--- invalid-unguarded-memcpy.ll
target datalayout = "e-p:64:64-p1:64:64"
%String = type { ptr addrspace(1), i64 }
%Plain24 = type { i64, i64, i64 }
@str_layout = external global %String
@p24_layout = external global %Plain24
@String.ti = external global i8, !RelatedType !0

define void @unguarded_oversized_memcpy() gc "cangjie" {
entry:
  %dst = alloca %Plain24, align 8
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @String.ti, i32 16)
  %payload = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  call void @llvm.memcpy.p0.p1.i64(ptr %dst, ptr addrspace(1) %payload, i64 24, i1 false)
  ret void
}

declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
!0 = !{%String undef}

;--- valid-lowered-and-dst-memcpy.ll
target datalayout = "e-p:64:64-p1:64:64"
%String = type { ptr addrspace(1), i64 }
%Plain24 = type { i64, i64, i64 }
@str_layout = external global %String
@p24_layout = external global %Plain24
@String.ti = external global i8, !RelatedType !0
@Plain24.ti = external global i8, !RelatedType !1

define void @lowered_and_dst_memcpy(i1 %extra) gc "cangjie" {
entry:
  %src = alloca %Plain24, align 8
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @String.ti, i32 16)
  %ti = load ptr, ptr addrspace(1) %obj, align 8
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Plain24.ti)
  %cond = and i1 %extra, %sub
  br i1 %cond, label %then, label %else

then:
  %payload = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %payload, ptr %src, i64 24, i1 false)
  ret void

else:
  ret void
}

declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare i1 @CJ_MCC_IsSubType(ptr, ptr)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1)
!0 = !{%String undef}
!1 = !{%Plain24 undef}

;--- invalid-tupletype-nonnull-ti.ll
target datalayout = "e-p:64:64-p1:64:64"
%String = type { ptr addrspace(1), i64 }
%Plain24 = type { i64, i64, i64 }
@str_layout = external global %String
@p24_layout = external global %Plain24
@String.ti = external global i8, !RelatedType !0
@Plain24.ti = external global i8, !RelatedType !1

define void @tupletype_nonnull_ti() gc "cangjie" {
entry:
  %dst24 = alloca %Plain24, align 8
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @String.ti, i32 16)
  %c = call i1 @llvm.cj.is.tupletype.of(ptr addrspace(1) %obj, ptr @Plain24.ti, ptr @Plain24.ti)
  br i1 %c, label %then, label %else

then:
  %p = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  call void @llvm.memcpy.p0.p1.i64(ptr %dst24, ptr addrspace(1) %p, i64 24, i1 false)
  ret void

else:
  ret void
}

declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare i1 @llvm.cj.is.tupletype.of(ptr addrspace(1), ptr, ptr)
declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
!0 = !{%String undef}
!1 = !{%Plain24 undef}

; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -verify-machineinstrs -filetype=null %s

; Verify that CJStructTypeGCInfo::insertNonArrayTypeGCInfo uses StructLayout
; element offsets and respects StructType::isPacked() so packed structs with
; unaligned fields neither fail the layout size assertion nor miscompute GC
; pointer bitmap offsets.

%PackedHdr = type <{ i8, i64 }>
%PackedWithRef = type <{ i8, i64, [7 x i8], ptr addrspace(1) }>
%PackedNested = type <{ i8, { i8, i64 } }>
%InnerPackedRef = type <{ [7 x i8], ptr addrspace(1) }>
%OuterPackedRef = type <{ i8, %InnerPackedRef }>
%DeepPackedRef = type <{ i8, <{ i8, <{ [6 x i8], ptr addrspace(1) }> }> }>

declare void @llvm.cj.gcread.struct(ptr, ptr addrspace(1), ptr addrspace(1), i64)
declare void @llvm.cj.gcwrite.struct(ptr addrspace(1), ptr addrspace(1), ptr, i64)

; 9-byte packed struct without GC references -> inline empty bitmap (1 << 63).
; CHECK-LABEL: define void @read_packed_hdr(
; CHECK:       call void @CJ_MCC_ReadStructField(ptr %dst, ptr addrspace(1) %obj, ptr addrspace(1) %src, i64 9, ptr inttoptr (i64 -9223372036854775808 to ptr))
define void @read_packed_hdr(ptr %dst, ptr addrspace(1) %obj, ptr addrspace(1) %src) gc "cangjie" {
  call void @llvm.cj.gcread.struct(ptr %dst, ptr addrspace(1) %obj, ptr addrspace(1) %src, i64 9), !AggType !0
  ret void
}

; 24-byte packed struct with GC reference at byte offset 16 (slot 2) ->
; inline bitmap (1 << 63) | (1 << 2) = -9223372036854775804.
; CHECK-LABEL: define void @write_packed_with_ref(
; CHECK:       call void @CJ_MCC_WriteStructField(ptr addrspace(1) %obj, ptr addrspace(1) %dst, i64 24, ptr addrspace(1) %{{.*}}, i64 24, ptr inttoptr (i64 -9223372036854775804 to ptr))
define void @write_packed_with_ref(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.struct(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr %src, i64 24), !AggType !1
  ret void
}

; 17-byte packed struct containing an unpacked struct without GC references.
; CHECK-LABEL: define void @read_packed_nested(
; CHECK:       call void @CJ_MCC_ReadStructField(ptr %dst, ptr addrspace(1) %obj, ptr addrspace(1) %src, i64 17, ptr inttoptr (i64 -9223372036854775808 to ptr))
define void @read_packed_nested(ptr %dst, ptr addrspace(1) %obj, ptr addrspace(1) %src) gc "cangjie" {
  call void @llvm.cj.gcread.struct(ptr %dst, ptr addrspace(1) %obj, ptr addrspace(1) %src, i64 17), !AggType !2
  ret void
}

; Nested packed struct where the inner struct starts at outer offset 1 and its
; GC reference field lies at inner offset 7 -> true outer offset 8 (slot 1) ->
; inline bitmap (1 << 63) | (1 << 1) = -9223372036854775806.
; CHECK-LABEL: define void @write_nested_packed_ref(
; CHECK:       call void @CJ_MCC_WriteStructField(ptr addrspace(1) %obj, ptr addrspace(1) %dst, i64 16, ptr addrspace(1) %{{.*}}, i64 16, ptr inttoptr (i64 -9223372036854775806 to ptr))
define void @write_nested_packed_ref(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.struct(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr %src, i64 16), !AggType !3
  ret void
}

; Doubly-nested packed struct accumulating outer offsets 1 + 1 + 6 = 8 (slot 1).
; CHECK-LABEL: define void @write_deep_nested_packed_ref(
; CHECK:       call void @CJ_MCC_WriteStructField(ptr addrspace(1) %obj, ptr addrspace(1) %dst, i64 16, ptr addrspace(1) %{{.*}}, i64 16, ptr inttoptr (i64 -9223372036854775806 to ptr))
define void @write_deep_nested_packed_ref(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.struct(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr %src, i64 16), !AggType !4
  ret void
}

!0 = !{%PackedHdr undef}
!1 = !{%PackedWithRef undef}
!2 = !{%PackedNested undef}
!3 = !{%OuterPackedRef undef}
!4 = !{%DeepPackedRef undef}

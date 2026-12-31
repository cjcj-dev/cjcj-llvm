; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s

; Verify CJStructTypeGCInfo handles <N x ptr addrspace(1)> fields in GCTib
; bitmaps and handles 2^32 zero-size array element counts without 32-bit
; cursor wraparound.

%VecOnly = type { <2 x ptr addrspace(1)> }
%PadAndVec = type { i64, <2 x ptr addrspace(1)> }
%HugeZeroArray = type { [4294967296 x {}], ptr addrspace(1) }

declare void @llvm.cj.gcwrite.struct(ptr addrspace(1), ptr addrspace(1), ptr, i64)

; Slots 0 and 1 are AS1 lanes -> (1 << 63) | 0x3 = -9223372036854775805.
; CHECK-LABEL: define void @write_vec_only(
; CHECK:       call void @CJ_MCC_WriteStructField(ptr addrspace(1) %obj, ptr addrspace(1) %dst, i64 16, ptr addrspace(1) %{{.*}}, i64 16, ptr inttoptr (i64 -9223372036854775805 to ptr))
define void @write_vec_only(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.struct(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr %src, i64 16), !AggType !0
  ret void
}

; <2 x ptr addrspace(1)> is 16-byte aligned at byte offset 16 (slots 2 and 3)
; -> (1 << 63) | 0xC = -9223372036854775796.
; CHECK-LABEL: define void @write_pad_and_vec(
; CHECK:       call void @CJ_MCC_WriteStructField(ptr addrspace(1) %obj, ptr addrspace(1) %dst, i64 32, ptr addrspace(1) %{{.*}}, i64 32, ptr inttoptr (i64 -9223372036854775796 to ptr))
define void @write_pad_and_vec(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.struct(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr %src, i64 32), !AggType !1
  ret void
}

; 2^32 zero-size elements followed by AS1 pointer at slot 0
; -> (1 << 63) | 0x1 = -9223372036854775807.
; CHECK-LABEL: define void @write_huge_zero_array(
; CHECK:       call void @CJ_MCC_WriteStructField(ptr addrspace(1) %obj, ptr addrspace(1) %dst, i64 8, ptr addrspace(1) %{{.*}}, i64 8, ptr inttoptr (i64 -9223372036854775807 to ptr))
define void @write_huge_zero_array(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.struct(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr %src, i64 8), !AggType !2
  ret void
}

!0 = !{%VecOnly undef}
!1 = !{%PadAndVec undef}
!2 = !{%HugeZeroArray undef}

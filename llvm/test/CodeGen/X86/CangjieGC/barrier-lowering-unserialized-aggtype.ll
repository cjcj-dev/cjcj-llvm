; REQUIRES: webassembly-registered-target
; RUN: split-file %s %t
; RUN: llc --cangjie-pipeline -mtriple=x86_64 -print-after=cj-barrier-lowering \
; RUN:   -o /dev/null < %t/main.ll 2>&1 \
; RUN:   | FileCheck %t/main.ll --check-prefixes=CHECK,X86
; RUN: llc --cangjie-pipeline -mtriple=wasm32-unknown-wasi \
; RUN:   -print-after=cj-barrier-lowering -o /dev/null < %t/main.ll 2>&1 \
; RUN:   | FileCheck %t/main.ll --check-prefixes=CHECK,WASM
; RUN: not llc --cangjie-pipeline -mtriple=x86_64 -o /dev/null \
; RUN:   %t/malformed-aggtype.ll 2>&1 | FileCheck %s --check-prefix=MALFORMED
; RUN: not llc --cangjie-pipeline -mtriple=wasm32-unknown-wasi -o /dev/null \
; RUN:   %t/unproven-size.ll 2>&1 | FileCheck %s --check-prefix=UNPROVEN

; AggType carries the StructType directly as ConstantAsMetadata (!{%rec undef}
; or literal struct), and Wasm32 / large bitmaps use content-addressed
; .cj.bitmap.<hex> globals. Malformed AggType or missing AggType with unproven
; operands must fail closed.

;--- main.ll
%rec = type { i8 addrspace(1)*, i64, i64 }

; CHECK-LABEL: define void @write_named_aggtype(
; The reference word at offset 0 is the only bitmap bit (bit 63 tags inline).
; X86: call void @CJ_MCC_WriteStructField({{.*}}, i64 24, i8* [[TIB:inttoptr \(i64 -9223372036854775807 to i8\*\)]])
; WASM: call void @CJ_MCC_WriteStructField({{.*}}, i32 24, i8* [[TIB:bitcast \(%BitMapInstance\* @.cj.bitmap.01 to i8\*\)]])
; CHECK: ret void
define void @write_named_aggtype(i8 addrspace(1)* %base,
                                 i8 addrspace(1)* %dst) gc "cangjie" {
entry:
  %slot = alloca %rec, align 8
  %src = bitcast %rec* %slot to i8*
  call void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)* %base,
                                         i8 addrspace(1)* %dst,
                                         i8* %src, i64 24), !AggType !0
  ret void
}

; CHECK-LABEL: define void @write_literal_aggtype(
; CHECK: call void @CJ_MCC_WriteStructField({{.*}}, i{{32|64}} 24, i8* [[TIB]])
; CHECK: ret void
define void @write_literal_aggtype(i8 addrspace(1)* %base,
                                   i8 addrspace(1)* %dst,
                                   i8* %src) gc "cangjie" {
entry:
  call void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)* %base,
                                         i8 addrspace(1)* %dst,
                                         i8* %src, i64 24), !AggType !1
  ret void
}

declare void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)*,
                                          i8 addrspace(1)*, i8*, i64)

!0 = !{%rec undef}
!1 = !{{ i8 addrspace(1)*, i64, i64 } undef}

; MALFORMED: CJBarrierLowering: malformed AggType
; UNPROVEN: CJBarrierLowering: missing AggType

;--- malformed-aggtype.ll
; Legacy string-only AggType is rejected fail-closed.
define void @write(i8 addrspace(1)* %base, i8 addrspace(1)* %dst,
                   i8* %src) gc "cangjie" {
entry:
  call void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)* %base,
                                         i8 addrspace(1)* %dst,
                                         i8* %src, i64 24), !AggType !0
  ret void
}
declare void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)*,
                                          i8 addrspace(1)*, i8*, i64)
!0 = !{!"Struct-missing"}

;--- unproven-size.ll
; Missing AggType with a stack struct whose size differs from the copy fails closed.
%small = type { i8 addrspace(1)*, i64 }
define void @write(i8 addrspace(1)* %base, i8 addrspace(1)* %dst) gc "cangjie" {
entry:
  %slot = alloca %small, align 8
  %src = bitcast %small* %slot to i8*
  call void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)* %base,
                                         i8 addrspace(1)* %dst,
                                         i8* %src, i64 24)
  ret void
}
declare void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)*,
                                          i8 addrspace(1)*, i8*, i64)

; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<O2>' -verify-each -S %s | FileCheck %s --check-prefixes=IR,IR-X64
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<O2>' -verify-each %s | llc -mtriple=x86_64-unknown-linux-gnu -O2 -o - | FileCheck %s --check-prefix=ASM-X64
; RUN: opt --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -passes='default<O2>' -verify-each %s | llc -mtriple=aarch64-unknown-linux-gnu -O2 -o - | FileCheck %s --check-prefix=ASM-A64
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<Os>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<O0>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP
; RUN: opt --cangjie-pipeline -cangjie-lto -mtriple=x86_64-unknown-linux-gnu -passes='default<O2>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP
; RUN: opt --cangjie-pipeline -mtriple=wasm32-unknown-unknown -data-layout=e-m:e-p:32:32-p10:8:8-p20:8:8-i64:64-n32:64-S128 -passes='default<O2>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }

@Target.ti = internal global %TypeInfo { ptr null, i8 -128, i8 0, i16 0, i32 0, ptr null, i32 0, i8 1, i8 0, i16 1, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null } #0
@Other.ti = internal global %TypeInfo { ptr null, i8 -128, i8 0, i16 0, i32 0, ptr null, i32 0, i8 1, i8 0, i16 1, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null } #0

declare i1 @CJ_MCC_IsSubType(ptr, ptr) #1
declare void @side_yes(i64) #2
declare void @side_no(i64) #2

; Known non-null superTI feeding a conditional branch threads directly to yes
; without null check or intermediate phi, and updates PHIs in both successors.
; IR-LABEL: define i64 @branch_known_nonnull(
; IR: check:
; IR: %subtype.ne = icmp ne ptr %{{.*}}, @Target.ti
; IR-NEXT: br i1 %subtype.ne, label %subtype.slow, label %yes, !prof [[SUB_PROF:![0-9]+]]
; IR: subtype.slow:
; IR-NEXT: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %{{.*}}, ptr {{(nonnull )?}}@Target.ti)
; IR-NEXT: br i1 %sub, label %yes, label %no
; IR: yes:
; IR-NEXT: %y = phi i64 [ %a, %check ], [ %c, %alt ], [ %a, %subtype.slow ]
; IR: no:
; IR-NEXT: %n = phi i64 [ %b, %subtype.slow ], [ %c, %alt ]
;
; ASM-X64-LABEL: branch_known_nonnull:
; ASM-X64: cmpq
; ASM-X64: je
; ASM-X64: callq CJ_MCC_IsSubType
;
; ASM-A64-LABEL: branch_known_nonnull:
; ASM-A64: cmp
; ASM-A64: b.ne
; ASM-A64: bl CJ_MCC_IsSubType
;
; SKIP-LABEL: define i64 @branch_known_nonnull(
; SKIP-NOT: subtype.slow
; SKIP: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %ti, ptr {{(nonnull )?}}@Target.ti)
define i64 @branch_known_nonnull(ptr noundef %ti, i1 %use_alt, i1 %alt_yes, i64 %a, i64 %b, i64 %c) gc "cangjie" {
entry:
  br i1 %use_alt, label %alt, label %check
alt:
  br i1 %alt_yes, label %yes, label %no
check:
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Target.ti)
  br i1 %sub, label %yes, label %no
yes:
  %y = phi i64 [ %a, %check ], [ %c, %alt ]
  call void @side_yes(i64 %y)
  ret i64 %y
no:
  %n = phi i64 [ %b, %check ], [ %c, %alt ]
  call void @side_no(i64 %n)
  ret i64 %n
}

; Dynamic nullable superTI checks both ti != superTI and superTI == null,
; merging fast true and slow result via phi when not feeding a branch directly.
; IR-LABEL: define i1 @dynamic_nullable_value(
; IR: %subtype.ne = icmp ne ptr %{{.*}}, %{{.*}}
; IR-NEXT: %subtype.super.null = icmp eq ptr %{{.*}}, null
; IR-NEXT: %subtype.need.slow = or i1 %subtype.ne, %subtype.super.null
; IR-NEXT: br i1 %subtype.need.slow, label %subtype.slow, label %subtype.cont, !prof [[SUB_PROF]]
; IR: subtype.slow:
; IR-NEXT: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %{{.*}}, ptr %{{.*}})
; IR-NEXT: br label %subtype.cont
; IR: subtype.cont:
; IR-NEXT: %subtype.res = phi i1 [ true, %entry ], [ %sub, %subtype.slow ]
; IR-NEXT: ret i1 %subtype.res
;
; SKIP-LABEL: define i1 @dynamic_nullable_value(
; SKIP-NOT: subtype.slow
; SKIP: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %ti, ptr %super)
define i1 @dynamic_nullable_value(ptr noundef %ti, ptr noundef %super) gc "cangjie" {
entry:
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr %super)
  ret i1 %sub
}

; Operand bundles on the slow call are preserved intact.
; IR-LABEL: define i1 @subtype_with_bundle(
; IR: subtype.slow:
; IR-NEXT: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %{{.*}}, ptr {{(nonnull )?}}@Target.ti) [ "deopt"(i32 9) ]
; IR: subtype.cont:
; IR-NEXT: %subtype.res = phi i1 [ true, %entry ], [ %sub, %subtype.slow ]
define i1 @subtype_with_bundle(ptr noundef %ti) gc "cangjie" {
entry:
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Target.ti) [ "deopt"(i32 9) ]
  ret i1 %sub
}

; Per-function optsize skips inline expansion even under -O2.
; IR-LABEL: define i1 @subtype_optsize(
; IR-NOT: subtype.slow
; IR: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %ti, ptr {{(nonnull )?}}@Target.ti)
define i1 @subtype_optsize(ptr noundef %ti) optsize gc "cangjie" {
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Target.ti)
  ret i1 %sub
}

; Constant same-TypeInfo is still folded away by CJDevirtualOpt with no call.
; IR-LABEL: define i1 @devirt_constant_same(
; IR-NOT: CJ_MCC_IsSubType
; IR-NOT: subtype.slow
; IR: ret i1 true
define i1 @devirt_constant_same() gc "cangjie" {
  %sub = call i1 @CJ_MCC_IsSubType(ptr @Target.ti, ptr @Target.ti)
  ret i1 %sub
}

; IR-X64-DAG: [[SUB_PROF]] = !{!"branch_weights", i32 1, i32 8}

attributes #0 = { "CFileKlass" }
attributes #1 = { nounwind readnone willreturn "cj-runtime" "gc-leaf-function" }
attributes #2 = { nounwind "gc-leaf-function" }

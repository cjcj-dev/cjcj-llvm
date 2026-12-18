; Regular (full) LTO whole-program devirtualization over Cangjie `.ft`
; function tables (docs/design/thinlto_wpd_devirtualization.md 3.3).
;
; The `.ft` pointer a lowered Cangjie virtual call loads is not necessarily the
; address of a `.ft` global: CJ_MCC_UpdateVMT may publish a runtime-allocated
; copy of the table (TypeInfo::TryUpdateExtensionData). Only the function
; pointers stored in the slots are guaranteed to come from `.ft` globals
; carrying the `_CJT.vt.<I>` type id. WPD may therefore only use the set of
; slot targets (single-implementation devirtualization); every optimization
; that depends on the table's address or on the bytes around it (virtual
; constant propagation, unique return value, branch funnels) must stay off,
; and the `.ft` globals must not be rebuilt. The x86_64 triple makes branch
; funnels reachable.
;
; RUN: opt -S -passes=wholeprogramdevirt %s -o - \
; RUN:   | FileCheck %s --implicit-check-not=branch_funnel --implicit-check-not=__typeid_
; RUN: opt -S -passes=wholeprogramdevirt -pass-remarks=wholeprogramdevirt %s -o /dev/null 2>&1 \
; RUN:   | FileCheck %s --check-prefix=REMARK --implicit-check-not=virtual-const-prop \
; RUN:       --implicit-check-not=unique-ret-val --implicit-check-not=uniform-ret-val \
; RUN:       --implicit-check-not=branch-funnel

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }

@B.ti = external global %TypeInfo
@C.ti = external global %TypeInfo

; Class A introduces five slots; B and C implement them. Layout:
; [foo, bar, k, flag, u, outerTI x 5].
;   foo  (0): two implementations that are not constant.
;   bar  (8): a single implementation.
;   k   (16): two readnone implementations returning different i64 constants.
;   flag(24): two readnone implementations returning true / false.
;   u   (32): two readnone implementations returning the same constant.
; The tables must come out of WPD unchanged.
; CHECK: @"B_ed_default:A.ft" = private constant [10 x ptr] [ptr @B.foo, ptr @B.bar, ptr @B.k, ptr @B.flag, ptr @B.u, ptr @B.ti, ptr @B.ti, ptr @B.ti, ptr @B.ti, ptr @B.ti], !type !{{[0-9]+}}{{$}}
; CHECK: @"C_ed_default:A.ft" = private constant [10 x ptr] [ptr @C.foo, ptr @B.bar, ptr @C.k, ptr @C.flag, ptr @C.u, ptr @C.ti, ptr @C.ti, ptr @C.ti, ptr @C.ti, ptr @C.ti], !type !{{[0-9]+}}{{$}}
@"B_ed_default:A.ft" = private constant [10 x ptr] [ptr @B.foo, ptr @B.bar, ptr @B.k, ptr @B.flag, ptr @B.u, ptr @B.ti, ptr @B.ti, ptr @B.ti, ptr @B.ti, ptr @B.ti], !type !0, !vcall_visibility !2
@"C_ed_default:A.ft" = private constant [10 x ptr] [ptr @C.foo, ptr @B.bar, ptr @C.k, ptr @C.flag, ptr @C.u, ptr @C.ti, ptr @C.ti, ptr @C.ti, ptr @C.ti, ptr @C.ti], !type !0, !vcall_visibility !2

; Class S: one table is shorter than the other, and the longer one has an
; empty (null) slot.
; CHECK: @"S1_ed_default:S.ft" = private constant [1 x ptr] [ptr @S.one], !type !{{[0-9]+}}{{$}}
; CHECK: @"S2_ed_default:S.ft" = private constant [3 x ptr] [ptr @S.one, ptr null, ptr @S.three], !type !{{[0-9]+}}{{$}}
@"S1_ed_default:S.ft" = private constant [1 x ptr] [ptr @S.one], !type !4, !vcall_visibility !2
@"S2_ed_default:S.ft" = private constant [3 x ptr] [ptr @S.one, ptr null, ptr @S.three], !type !4, !vcall_visibility !2

declare i64 @ext(ptr addrspace(1))

define i64 @B.foo(ptr addrspace(1) %this) {
  %r = call i64 @ext(ptr addrspace(1) %this)
  ret i64 %r
}
define i64 @C.foo(ptr addrspace(1) %this) {
  %r = call i64 @ext(ptr addrspace(1) %this)
  %s = add i64 %r, 1
  ret i64 %s
}
define i64 @B.bar(ptr addrspace(1) %this) {
  %r = call i64 @ext(ptr addrspace(1) %this)
  ret i64 %r
}
define i64 @B.k(ptr addrspace(1) %this) readnone { ret i64 1 }
define i64 @C.k(ptr addrspace(1) %this) readnone { ret i64 2 }
define i1 @B.flag(ptr addrspace(1) %this) readnone { ret i1 true }
define i1 @C.flag(ptr addrspace(1) %this) readnone { ret i1 false }
define i64 @B.u(ptr addrspace(1) %this) readnone { ret i64 7 }
define i64 @C.u(ptr addrspace(1) %this) readnone { ret i64 7 }
define i64 @S.one(ptr addrspace(1) %this) {
  %r = call i64 @ext(ptr addrspace(1) %this)
  ret i64 %r
}
define i64 @S.three(ptr addrspace(1) %this) {
  %r = call i64 @ext(ptr addrspace(1) %this)
  ret i64 %r
}

; Single implementation: devirtualized to a direct call.
; CHECK-LABEL: define i64 @call_bar(
; CHECK: call i64 @B.bar(ptr addrspace(1) %obj)
define i64 @call_bar(ptr addrspace(1) %obj, ptr %ft) {
  %t = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.default:A")
  call void @llvm.assume(i1 %t)
  %slot = getelementptr ptr, ptr %ft, i64 1
  %fp = load ptr, ptr %slot, align 8, !invariant.load !3
  %w = call ptr @llvm.cj.vfe.info(ptr %fp, metadata !1, i64 1)
  %r = call i64 %w(ptr addrspace(1) %obj)
  ret i64 %r
}

; Two non-constant implementations: no branch funnel keyed on the table
; address, the call stays indirect.
; CHECK-LABEL: define i64 @call_foo(
; CHECK: [[W:%.*]] = call ptr @llvm.cj.vfe.info(ptr %fp, metadata !{{[0-9]+}}, i64 0)
; CHECK-NEXT: [[R:%.*]] = call i64 [[W]](ptr addrspace(1) %obj)
; CHECK-NEXT: ret i64 [[R]]
define i64 @call_foo(ptr addrspace(1) %obj, ptr %ft) {
  %t = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.default:A")
  call void @llvm.assume(i1 %t)
  %fp = load ptr, ptr %ft, align 8, !invariant.load !3
  %w = call ptr @llvm.cj.vfe.info(ptr %fp, metadata !1, i64 0)
  %r = call i64 %w(ptr addrspace(1) %obj)
  ret i64 %r
}

; Different constant returns: no virtual constant propagation (which would
; load from bytes next to a possibly runtime-allocated table).
; CHECK-LABEL: define i64 @call_k(
; CHECK: [[W:%.*]] = call ptr @llvm.cj.vfe.info(ptr %fp, metadata !{{[0-9]+}}, i64 2)
; CHECK-NEXT: [[R:%.*]] = call i64 [[W]](ptr addrspace(1) %obj)
; CHECK-NEXT: ret i64 [[R]]
define i64 @call_k(ptr addrspace(1) %obj, ptr %ft) {
  %t = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.default:A")
  call void @llvm.assume(i1 %t)
  %slot = getelementptr ptr, ptr %ft, i64 2
  %fp = load ptr, ptr %slot, align 8, !invariant.load !3
  %w = call ptr @llvm.cj.vfe.info(ptr %fp, metadata !1, i64 2)
  %r = call i64 %w(ptr addrspace(1) %obj)
  ret i64 %r
}

; One `true` implementation: no unique-return-value comparison of the table
; pointer against the static `.ft` address.
; CHECK-LABEL: define i1 @call_flag(
; CHECK: [[W:%.*]] = call ptr @llvm.cj.vfe.info(ptr %fp, metadata !{{[0-9]+}}, i64 3)
; CHECK-NEXT: [[R:%.*]] = call i1 [[W]](ptr addrspace(1) %obj)
; CHECK-NEXT: ret i1 [[R]]
define i1 @call_flag(ptr addrspace(1) %obj, ptr %ft) {
  %t = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.default:A")
  call void @llvm.assume(i1 %t)
  %slot = getelementptr ptr, ptr %ft, i64 3
  %fp = load ptr, ptr %slot, align 8, !invariant.load !3
  %w = call ptr @llvm.cj.vfe.info(ptr %fp, metadata !1, i64 3)
  %r = call i1 %w(ptr addrspace(1) %obj)
  ret i1 %r
}

; Only single-implementation devirtualization is enabled for Cangjie tables,
; so a uniform return value is not folded either.
; CHECK-LABEL: define i64 @call_u(
; CHECK: [[W:%.*]] = call ptr @llvm.cj.vfe.info(ptr %fp, metadata !{{[0-9]+}}, i64 4)
; CHECK-NEXT: [[R:%.*]] = call i64 [[W]](ptr addrspace(1) %obj)
; CHECK-NEXT: ret i64 [[R]]
define i64 @call_u(ptr addrspace(1) %obj, ptr %ft) {
  %t = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.default:A")
  call void @llvm.assume(i1 %t)
  %slot = getelementptr ptr, ptr %ft, i64 4
  %fp = load ptr, ptr %slot, align 8, !invariant.load !3
  %w = call ptr @llvm.cj.vfe.info(ptr %fp, metadata !1, i64 4)
  %r = call i64 %w(ptr addrspace(1) %obj)
  ret i64 %r
}

; A load from the outerTI part of the table (not a function) and a load past
; the end of every table: left alone, no crash.
; CHECK-LABEL: define i64 @call_outer_ti(
; CHECK: [[R:%.*]] = call i64 %fp(ptr addrspace(1) %obj)
; CHECK-NEXT: ret i64 [[R]]
define i64 @call_outer_ti(ptr addrspace(1) %obj, ptr %ft) {
  %t = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.default:A")
  call void @llvm.assume(i1 %t)
  %slot = getelementptr ptr, ptr %ft, i64 5
  %fp = load ptr, ptr %slot, align 8, !invariant.load !3
  %r = call i64 %fp(ptr addrspace(1) %obj)
  ret i64 %r
}

; CHECK-LABEL: define i64 @call_out_of_range(
; CHECK: [[R:%.*]] = call i64 %fp(ptr addrspace(1) %obj)
; CHECK-NEXT: ret i64 [[R]]
define i64 @call_out_of_range(ptr addrspace(1) %obj, ptr %ft) {
  %t = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.default:A")
  call void @llvm.assume(i1 %t)
  %slot = getelementptr ptr, ptr %ft, i64 20
  %fp = load ptr, ptr %slot, align 8, !invariant.load !3
  %r = call i64 %fp(ptr addrspace(1) %obj)
  ret i64 %r
}

; Slot 0 of S has a single implementation in both tables.
; CHECK-LABEL: define i64 @call_s_one(
; CHECK: call i64 @S.one(ptr addrspace(1) %obj)
define i64 @call_s_one(ptr addrspace(1) %obj, ptr %ft) {
  %t = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.default:S")
  call void @llvm.assume(i1 %t)
  %fp = load ptr, ptr %ft, align 8, !invariant.load !3
  %w = call ptr @llvm.cj.vfe.info(ptr %fp, metadata !5, i64 0)
  %r = call i64 %w(ptr addrspace(1) %obj)
  ret i64 %r
}

; Slot 1 of S is missing from S1 and null in S2; slot 2 is missing from S1.
; CHECK-LABEL: define i64 @call_s_short(
; CHECK: [[W1:%.*]] = call ptr @llvm.cj.vfe.info(ptr %fp1, metadata !{{[0-9]+}}, i64 1)
; CHECK-NEXT: [[R1:%.*]] = call i64 [[W1]](ptr addrspace(1) %obj)
; CHECK: [[W2:%.*]] = call ptr @llvm.cj.vfe.info(ptr %fp2, metadata !{{[0-9]+}}, i64 2)
; CHECK-NEXT: [[R2:%.*]] = call i64 [[W2]](ptr addrspace(1) %obj)
define i64 @call_s_short(ptr addrspace(1) %obj, ptr %ft) {
  %t = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.default:S")
  call void @llvm.assume(i1 %t)
  %slot1 = getelementptr ptr, ptr %ft, i64 1
  %fp1 = load ptr, ptr %slot1, align 8, !invariant.load !3
  %w1 = call ptr @llvm.cj.vfe.info(ptr %fp1, metadata !5, i64 1)
  %r1 = call i64 %w1(ptr addrspace(1) %obj)
  %slot2 = getelementptr ptr, ptr %ft, i64 2
  %fp2 = load ptr, ptr %slot2, align 8, !invariant.load !3
  %w2 = call ptr @llvm.cj.vfe.info(ptr %fp2, metadata !5, i64 2)
  %r2 = call i64 %w2(ptr addrspace(1) %obj)
  %s = add i64 %r1, %r2
  ret i64 %s
}

; REMARK-DAG: remark: {{.*}} single-impl: devirtualized a call to B.bar
; REMARK-DAG: remark: {{.*}} single-impl: devirtualized a call to S.one

declare i1 @llvm.type.test(ptr, metadata)
declare void @llvm.assume(i1)
declare ptr @llvm.cj.vfe.info(ptr, metadata, i64)

!0 = !{i64 0, !"_CJT.vt.default:A"}
!1 = !{!"default:A.ti"}
!2 = !{i64 1}
!3 = !{}
!4 = !{i64 0, !"_CJT.vt.default:S"}
!5 = !{!"default:S.ti"}

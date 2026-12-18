; Whole-program devirtualization of a lowered Cangjie virtual call
; (docs/design/thinlto_wpd_devirtualization.md 3.3). This is the shape after
; the LTO link has turned llvm.public.type.test into llvm.type.test and
; tightened the `.ft` tables' vcall visibility under whole-program visibility.
; The slot load is wrapped in llvm.cj.vfe.info; WPD must look through it to
; the real indirect call and leave the intrinsic call itself alone.
; RUN: opt -S -passes=wholeprogramdevirt,verify -pass-remarks=wholeprogramdevirt %s 2>&1 | FileCheck %s

; CHECK: remark: {{.*}} single-impl: devirtualized a call to B.bar
; CHECK-NOT: devirtualized a call to {{B|C}}.foo

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }

@B.ti = external global %TypeInfo
@C.ti = external global %TypeInfo

; Two `.ft` tables for class A's slots: [fn_0, fn_1, outerTI_0, outerTI_1].
; Slot 0 has two implementations, slot 1 only one.
@"B_ed_default:A.ft" = private constant [4 x ptr] [ptr @B.foo, ptr @B.bar, ptr @B.ti, ptr @B.ti], !type !0, !vcall_visibility !2
@"C_ed_default:A.ft" = private constant [4 x ptr] [ptr @C.foo, ptr @B.bar, ptr @C.ti, ptr @B.ti], !type !0, !vcall_visibility !2

; The bodies call @ext so that virtual constant propagation does not apply
; and only single-implementation devirtualization is exercised.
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

; CHECK-LABEL: define i64 @call_foo(
; CHECK: [[W:%.*]] = call ptr @llvm.cj.vfe.info(ptr %fp, metadata !{{[0-9]+}}, i64 0)
; CHECK: call i64 [[W]](ptr addrspace(1) %obj)
define i64 @call_foo(ptr addrspace(1) %obj, ptr %ft) {
  %t = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.default:A")
  call void @llvm.assume(i1 %t)
  %fp = load ptr, ptr %ft, align 8, !invariant.load !3
  %w = call ptr @llvm.cj.vfe.info(ptr %fp, metadata !1, i64 0)
  %r = call i64 %w(ptr addrspace(1) %obj)
  ret i64 %r
}

declare i1 @llvm.type.test(ptr, metadata)
declare void @llvm.assume(i1)
declare ptr @llvm.cj.vfe.info(ptr, metadata, i64)

!0 = !{i64 0, !"_CJT.vt.default:A"}
!1 = !{!"default:A.ti"}
!2 = !{i64 1}
!3 = !{}

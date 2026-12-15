; RUN: opt --cangjie-pipeline -passes=function-specialization -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -passes="function-specialization,ipsccp,inline,instcombine,simplifycfg" -verify-each -S %s | FileCheck %s --check-prefix=PIPELINE
; RUN: opt --cangjie-pipeline -enable-cj-function-specialization=false -passes=function-specialization -verify-each -S %s | FileCheck %s --check-prefix=OFF

; 1. External-linkage looped function with constant-gated dead branch + loop
;    helper carrying constant a=1, c=4 (navier-stroke FluidField.linSolve shape).
;    Must preserve external definition, create internal specialized clones,
;    fold invC=0.25, and eliminate strict IEEE-754 `fmul %s, 1.0` after inline.
;
; CHECK: define void @ext_linsolve(
; CHECK-LABEL: define void @caller_project(
; CHECK: call void @ext_linsolve.[[SPEC1:[0-9]+]](ptr %x, ptr %x0, i64 %n, i64 1, i64 4)
; CHECK-LABEL: define void @caller_project_dup(
; CHECK: call void @ext_linsolve.[[SPEC1]](ptr %x, ptr %x0, i64 %n, i64 1, i64 4)
; CHECK-LABEL: define void @caller_diffuse(
; CHECK: call void @ext_linsolve(ptr %x, ptr %x0, i64 %n, i64 0, i64 1)
;
; PIPELINE-LABEL: define void @caller_project(
; PIPELINE: fadd double
; PIPELINE-NOT: sitofp i64
; PIPELINE-NOT: fmul double {{.*}}, 1.000000e+00
; PIPELINE: fmul double {{.*}}, 2.500000e-01
; PIPELINE: ret void
;
; OFF-LABEL: define void @caller_project(
; OFF: call void @ext_linsolve(ptr %x, ptr %x0, i64 %n, i64 1, i64 4)
; OFF-NOT: define internal void @ext_linsolve.

define void @ext_linsolve_body(ptr %x, ptr %x0, i64 %n, i64 %a, double %invC) inlinehint {
entry:
  %af = sitofp i64 %a to double
  %cmp0 = icmp sgt i64 %n, 1
  br i1 %cmp0, label %loop, label %exit

loop:
  %i = phi i64 [ 1, %entry ], [ %i.next, %loop ]
  %last = phi double [ 0.0, %entry ], [ %val, %loop ]
  %px = getelementptr inbounds double, ptr %x, i64 %i
  %px0 = getelementptr inbounds double, ptr %x0, i64 %i
  %v0 = load double, ptr %px0, align 8
  %v1 = load double, ptr %px, align 8
  %s1 = fadd double %last, %v1
  %m1 = fmul double %s1, %af
  %s2 = fadd double %v0, %m1
  %val = fmul double %s2, %invC
  store double %val, ptr %px, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

define void @ext_linsolve(ptr %x, ptr %x0, i64 %n, i64 %a, i64 %c) {
entry:
  %eqA = icmp eq i64 %a, 0
  %eqC = icmp eq i64 %c, 1
  %fast = select i1 %eqA, i1 %eqC, i1 false
  br i1 %fast, label %copy.check, label %iter.check

copy.check:
  %c0 = icmp sgt i64 %n, 0
  br i1 %c0, label %copy.loop, label %exit

copy.loop:
  %ci = phi i64 [ 0, %copy.check ], [ %ci.next, %copy.loop ]
  %p0 = getelementptr inbounds double, ptr %x0, i64 %ci
  %p1 = getelementptr inbounds double, ptr %x, i64 %ci
  %d0 = load double, ptr %p0, align 8
  %d1 = fadd double %d0, 0.0
  %d2 = fadd double %d1, 0.0
  %d3 = fadd double %d2, 0.0
  %d4 = fadd double %d3, 0.0
  %d5 = fadd double %d4, 0.0
  %d6 = fadd double %d5, 0.0
  %d7 = fadd double %d6, 0.0
  %d8 = fadd double %d7, 0.0
  %d9 = fadd double %d8, 0.0
  %d10 = fadd double %d9, 0.0
  store double %d10, ptr %p1, align 8
  %ci.next = add nuw nsw i64 %ci, 1
  %cdone = icmp eq i64 %ci.next, %n
  br i1 %cdone, label %exit, label %copy.loop

iter.check:
  %cf = sitofp i64 %c to double
  %invC = fdiv double 1.0, %cf
  br label %iter.loop

iter.loop:
  %k = phi i64 [ 0, %iter.check ], [ %k.next, %iter.loop ]
  call void @ext_linsolve_body(ptr %x, ptr %x0, i64 %n, i64 %a, double %invC)
  %k.next = add nuw nsw i64 %k, 1
  %kdone = icmp eq i64 %k.next, 20
  br i1 %kdone, label %exit, label %iter.loop

exit:
  ret void
}

define void @caller_project(ptr %x, ptr %x0, i64 %n) {
  call void @ext_linsolve(ptr %x, ptr %x0, i64 %n, i64 1, i64 4)
  ret void
}

; 2. Duplicate constant call site must reuse the SAME clone (no dead duplicates).
define void @caller_project_dup(ptr %x, ptr %x0, i64 %n) {
  call void @ext_linsolve(ptr %x, ptr %x0, i64 %n, i64 1, i64 4)
  ret void
}

define void @caller_diffuse(ptr %x, ptr %x0, i64 %n) {
  call void @ext_linsolve(ptr %x, ptr %x0, i64 %n, i64 0, i64 1)
  ret void
}

; 3. Direct loop power-of-2 FDiv specialization (exact IEEE-754 fdiv -> fmul),
;    while dynamic call site continues calling original external symbol.
; CHECK-LABEL: define void @caller_fdiv(
; CHECK: call void @ext_loop_fdiv.[[FDIVSPEC:[0-9]+]](ptr %x, i64 %n, double 4.000000e+00)
; CHECK: call void @ext_loop_fdiv(ptr %x, i64 %n, double %dyn)
define void @ext_loop_fdiv(ptr %x, i64 %n, double %scale) {
entry:
  %c = icmp sgt i64 %n, 0
  br i1 %c, label %loop, label %exit

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %p = getelementptr inbounds double, ptr %x, i64 %i
  %v = load double, ptr %p, align 8
  %q = fdiv double %v, %scale
  %t1 = fadd double %q, 1.0
  %t2 = fadd double %t1, 2.0
  %t3 = fadd double %t2, 3.0
  %t4 = fadd double %t3, 4.0
  %t5 = fadd double %t4, 5.0
  %t6 = fadd double %t5, 6.0
  %t7 = fadd double %t6, 7.0
  %t8 = fadd double %t7, 8.0
  %t9 = fadd double %t8, 9.0
  %t10 = fadd double %t9, 10.0
  %t11 = fadd double %t10, 11.0
  %t12 = fadd double %t11, 12.0
  %t13 = fadd double %t12, 13.0
  %t14 = fadd double %t13, 14.0
  %t15 = fadd double %t14, 15.0
  store double %t15, ptr %p, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

define void @caller_fdiv(ptr %x, i64 %n, double %dyn) {
  call void @ext_loop_fdiv(ptr %x, i64 %n, double 4.0)
  call void @ext_loop_fdiv(ptr %x, i64 %n, double %dyn)
  ret void
}

; 4. Negative controls: loop-free function, optsize function, and non-simplifying
;    FP constant (3.14) must NOT be specialized (zero code-size bloat).
; CHECK-LABEL: define double @caller_negatives(
; CHECK: call double @reject_no_loop(double %v, i64 1)
; CHECK: call void @reject_optsize(ptr %x, i64 %n, double 4.000000e+00)
; CHECK: call void @reject_non_simplifying_const(ptr %x, i64 %n, double 3.140000e+00)
; CHECK: call void @reject_cjinit_loop(ptr %x, i64 %n, double 4.000000e+00)
; CHECK-NOT: define internal {{.*}} @reject_no_loop.
; CHECK-NOT: define internal {{.*}} @reject_optsize.
; CHECK-NOT: define internal {{.*}} @reject_non_simplifying_const.
; CHECK-NOT: define internal {{.*}} @reject_cjinit_loop.

define double @reject_no_loop(double %v, i64 %a) {
entry:
  %af = sitofp i64 %a to double
  %m = fmul double %v, %af
  %t1 = fadd double %m, 1.0
  %t2 = fadd double %t1, 2.0
  %t3 = fadd double %t2, 3.0
  %t4 = fadd double %t3, 4.0
  %t5 = fadd double %t4, 5.0
  %t6 = fadd double %t5, 6.0
  %t7 = fadd double %t6, 7.0
  %t8 = fadd double %t7, 8.0
  %t9 = fadd double %t8, 9.0
  %t10 = fadd double %t9, 10.0
  %t11 = fadd double %t10, 11.0
  %t12 = fadd double %t11, 12.0
  %t13 = fadd double %t12, 13.0
  %t14 = fadd double %t13, 14.0
  %t15 = fadd double %t14, 15.0
  %t16 = fadd double %t15, 16.0
  %t17 = fadd double %t16, 17.0
  %t18 = fadd double %t17, 18.0
  %t19 = fadd double %t18, 19.0
  %t20 = fadd double %t19, 20.0
  %t21 = fadd double %t20, 21.0
  ret double %t21
}

define void @reject_optsize(ptr %x, i64 %n, double %scale) optsize {
entry:
  %c = icmp sgt i64 %n, 0
  br i1 %c, label %loop, label %exit

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %p = getelementptr inbounds double, ptr %x, i64 %i
  %v = load double, ptr %p, align 8
  %q = fdiv double %v, %scale
  store double %q, ptr %p, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

define void @reject_non_simplifying_const(ptr %x, i64 %n, double %k) {
entry:
  %c = icmp sgt i64 %n, 0
  br i1 %c, label %loop, label %exit

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %p = getelementptr inbounds double, ptr %x, i64 %i
  %v = load double, ptr %p, align 8
  %m = fmul double %v, %k
  %t1 = fadd double %m, 1.0
  %t2 = fadd double %t1, 2.0
  %t3 = fadd double %t2, 3.0
  %t4 = fadd double %t3, 4.0
  %t5 = fadd double %t4, 5.0
  %t6 = fadd double %t5, 6.0
  %t7 = fadd double %t6, 7.0
  %t8 = fadd double %t7, 8.0
  %t9 = fadd double %t8, 9.0
  %t10 = fadd double %t9, 10.0
  %t11 = fadd double %t10, 11.0
  %t12 = fadd double %t11, 12.0
  %t13 = fadd double %t12, 13.0
  %t14 = fadd double %t13, 14.0
  %t15 = fadd double %t14, 15.0
  store double %t15, ptr %p, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

define void @reject_cjinit_loop(ptr %x, i64 %n, double %scale) "cjinit" {
entry:
  %c = icmp sgt i64 %n, 0
  br i1 %c, label %loop, label %exit

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %p = getelementptr inbounds double, ptr %x, i64 %i
  %v = load double, ptr %p, align 8
  %q = fdiv double %v, %scale
  %t1 = fadd double %q, 1.0
  %t2 = fadd double %t1, 2.0
  %t3 = fadd double %t2, 3.0
  %t4 = fadd double %t3, 4.0
  %t5 = fadd double %t4, 5.0
  %t6 = fadd double %t5, 6.0
  %t7 = fadd double %t6, 7.0
  %t8 = fadd double %t7, 8.0
  %t9 = fadd double %t8, 9.0
  %t10 = fadd double %t9, 10.0
  %t11 = fadd double %t10, 11.0
  %t12 = fadd double %t11, 12.0
  %t13 = fadd double %t12, 13.0
  %t14 = fadd double %t13, 14.0
  %t15 = fadd double %t14, 15.0
  store double %t15, ptr %p, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

define double @caller_negatives(ptr %x, i64 %n, double %v) {
  %r = call double @reject_no_loop(double %v, i64 1)
  call void @reject_optsize(ptr %x, i64 %n, double 4.0)
  call void @reject_non_simplifying_const(ptr %x, i64 %n, double 3.14)
  call void @reject_cjinit_loop(ptr %x, i64 %n, double 4.0)
  ret double %r
}

; 5. Regression test (P0-1): external function that is BOTH directly called
;    with a constant AND passed as a callback argument to 1-arg and 3-arg
;    mismatched-type callees must specialize ONLY the direct call and NEVER
;    inspect callback call-site arguments or rewrite callback arguments.
declare void @take_fp(ptr)
declare void @take_fp3(ptr, i32, i32)
declare void @take_fp3_dbl(ptr, i32, double)

define void @ext_fn_addr_taken(ptr %x, i64 %n, double %scale) {
entry:
  %c = icmp sgt i64 %n, 0
  br i1 %c, label %loop, label %exit

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %p = getelementptr inbounds double, ptr %x, i64 %i
  %v = load double, ptr %p, align 8
  %q = fdiv double %v, %scale
  %t1 = fadd double %q, 1.0
  %t2 = fadd double %t1, 2.0
  %t3 = fadd double %t2, 3.0
  %t4 = fadd double %t3, 4.0
  %t5 = fadd double %t4, 5.0
  %t6 = fadd double %t5, 6.0
  %t7 = fadd double %t6, 7.0
  %t8 = fadd double %t7, 8.0
  %t9 = fadd double %t8, 9.0
  %t10 = fadd double %t9, 10.0
  %t11 = fadd double %t10, 11.0
  %t12 = fadd double %t11, 12.0
  %t13 = fadd double %t12, 13.0
  %t14 = fadd double %t13, 14.0
  %t15 = fadd double %t14, 15.0
  store double %t15, ptr %p, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; CHECK-LABEL: define void @caller_addr_taken(
; CHECK: call void @take_fp(ptr @ext_fn_addr_taken)
; CHECK: call void @take_fp3(ptr @ext_fn_addr_taken, i32 1, i32 4)
; CHECK: call void @take_fp3_dbl(ptr @ext_fn_addr_taken, i32 1, double 2.000000e+00)
; CHECK: call void @ext_fn_addr_taken.[[ADDRSPEC:[0-9]+]](ptr %x, i64 %n, double 4.000000e+00)
define void @caller_addr_taken(ptr %x, i64 %n) {
  call void @take_fp(ptr @ext_fn_addr_taken)
  call void @take_fp3(ptr @ext_fn_addr_taken, i32 1, i32 4)
  call void @take_fp3_dbl(ptr @ext_fn_addr_taken, i32 1, double 2.0)
  call void @ext_fn_addr_taken(ptr %x, i64 %n, double 4.0)
  ret void
}

; Clones are appended at the end of the module with internal linkage.
; CHECK: define internal void @ext_linsolve.[[SPEC1]](
; CHECK: call void @ext_linsolve_body(ptr %x, ptr %x0, i64 %n, i64 1, double 2.500000e-01)
; CHECK: define internal void @ext_loop_fdiv.[[FDIVSPEC]](
; CHECK: fdiv double %v, 4.000000e+00
; CHECK: define internal void @ext_fn_addr_taken.[[ADDRSPEC]](
; CHECK: fdiv double %v, 4.000000e+00
; CHECK-NOT: fdiv double %v, 2.000000e+00

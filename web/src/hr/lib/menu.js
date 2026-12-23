// أقسام شؤون الموظفين: كل قسم وصفحاته. نفس الترتيب في الموقع وفي «المزيد» بتاع التطبيق. pay = محتاجة صلاحية المرتبات
export const HR_GROUPS = [
  ['الرئيسية', [['', 'الرئيسية']]],
  ['الحضور', [['attendance', 'الحضور'], ['calendar', 'مين موجود']]],
  ['الطلبات', [['requests', 'الطلبات'], ['leave-year', 'رصيد السنة']]],
  ['الموظفين', [['employees', 'كل الموظفين'], ['announcements', 'الإعلانات'], ['assets', 'العهد'], ['forms', 'النماذج والخطابات'], ['onboarding', 'موظفين جداد'], ['recruitment', 'التوظيف']]],
  ['المرتبات', [['payroll', 'المرتبات', 'pay'], ['reports', 'التقارير']]],
  ['الإعدادات', [['rules', 'القواعد'], ['shifts', 'الورديات'], ['devices', 'أجهزة البصمة'], ['audit', 'السجل']]],
];
export const ME_PAGES = [['me', 'صفحتي'], ['my-attendance', 'حضوري'], ['request', 'طلب جديد'], ['my-pay', 'مرتبي'], ['app', 'التطبيق']];

// اللي المستخدم ده يشوفه: [{ label, pages }]. القسم اللي فيه صفحة واحدة بياخد اسمها
export function navGroups({ manage, payroll, linked }) {
  const out = !manage ? [] : HR_GROUPS.map(([label, pages]) => ({ label, pages: pages.filter((p) => p[2] !== 'pay' || payroll) }))
    .filter((g) => g.pages.length).map((g) => (g.pages.length === 1 ? { ...g, label: g.pages[0][1] } : g));
  if (linked) out.push({ label: 'صفحتي', pages: ME_PAGES, me: true });
  return out;
}

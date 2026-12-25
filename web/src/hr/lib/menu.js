// أقسام شؤون الموظفين: كل قسم وصفحاته. نفس الترتيب في الموقع وفي «المزيد» بتاع التطبيق. pay = محتاجة صلاحية المرتبات
export const HR_GROUPS = [
  ['الرئيسية', [['', 'الرئيسية']]],
  ['الحضور', [['attendance', 'الحضور'], ['calendar', 'مين موجود']]],
  ['الطلبات', [['requests', 'الإجازات والأذونات'], ['services', 'سلف ومصروفات وشهادات'], ['leave-year', 'رصيد السنة']]],
  ['الموظفين', [['employees', 'كل الموظفين'], ['org', 'الهيكل'], ['assets', 'العهد'], ['forms', 'النماذج والخطابات']]],
  ['التعيين والتطوير', [['recruitment', 'التوظيف'], ['onboarding', 'موظفين جداد'], ['reviews', 'تقييم الأداء'], ['training', 'التدريب']]],
  ['التواصل', [['announcements', 'الإعلانات'], ['policies', 'اللوايح'], ['complaints', 'الشكاوى والاقتراحات']]],
  ['المرتبات', [['payroll', 'المرتبات', 'pay'], ['reports', 'التقارير']]],
  ['الإعدادات', [['rules', 'القواعد'], ['shifts', 'الورديات'], ['devices', 'أجهزة البصمة'], ['audit', 'السجل']]],
];
export const ME_PAGES = [['me', 'صفحتي'], ['my-attendance', 'حضوري'], ['request', 'إجازة أو إذن'], ['my-services', 'خدماتي'], ['my-pay', 'مرتبي'], ['my-file', 'ملفي'], ['app', 'التطبيق']];

// اللي المستخدم ده يشوفه: [{ label, pages }]. القسم اللي فيه صفحة واحدة بياخد اسمها
export function navGroups({ manage, payroll, linked }) {
  const out = !manage ? [] : HR_GROUPS.map(([label, pages]) => ({ label, pages: pages.filter((p) => p[2] !== 'pay' || payroll) }))
    .filter((g) => g.pages.length).map((g) => (g.pages.length === 1 ? { ...g, label: g.pages[0][1] } : g));
  if (linked) out.push({ label: 'صفحتي', pages: ME_PAGES, me: true });
  return out;
}

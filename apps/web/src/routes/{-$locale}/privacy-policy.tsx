import { createFileRoute } from "@tanstack/react-router"
import { ContentPage } from "@/components/content-page"
import { useLocale, resolveLocale } from "@/i18n"
import { pageHead, cacheHeaders } from "@/lib/seo"

export const Route = createFileRoute("/{-$locale}/privacy-policy")({
  head: ({ params }) => {
    const locale = resolveLocale(params.locale) ?? "he"
    return pageHead({
      locale,
      path: "/privacy-policy",
      title: locale === "he" ? "Better Rail - מדיניות פרטיות" : "Better Rail - Privacy Policy",
      description:
        locale === "he"
          ? "מדיניות הפרטיות של אפליקציית ואתר בטר רייל: איזה מידע נאסף, לאיזו מטרה ומאיפה מגיעים הנתונים."
          : "The Better Rail privacy policy: what information is collected, why, and where our data comes from.",
    })
  },
  headers: () => cacheHeaders(3600, 86400),
  component: PrivacyPage,
})

function PrivacyPage() {
  const locale = useLocale()
  if (locale === "en") {
    return (
      <ContentPage title="Privacy Policy">
        <p className="site-page-content-text">
          At Better Rail, we prioritize your privacy and are dedicated to safeguarding your personal information.
        </p>
        <p className="site-page-content-text">
          We use PostHog to understand how the app and website are used and improve them. It collects an anonymous device
          identifier, device and OS details, interface language, and usage statistics, stored on PostHog's servers in the European
          Union.{" "}
          <strong>
            We don't store your favorite routes and your search history, and we don't share any of this information with third
            parties.
          </strong>
        </p>
        <p className="site-page-content-text">
          We use Sentry to monitor crashes and errors in the app. It collects device information, logs and diagnostic details, and
          records a session replay of sessions where an error occurred. Replays capture the app's screens only, contain no audio,
          and are not linked to you.
        </p>
        <p className="site-page-content-text">
          You always can opt out from this data collection by disabling the "Telemetry" option in the app's settings.
        </p>
        <h2 className="site-page-content-subtitle">Better Rail Live</h2>
        <p className="site-page-content-text">
          In the mobile app you have the option to get live updates on a specific train ride.
        </p>
        <p className="site-page-content-text">
          For this feature to work we keep the ride details during the time of the ride in an anonymized form. We also store logs
          to help us identify and resolve issues with the feature.
        </p>
        <h2 className="site-page-content-subtitle">Jerusalem travel vouchers</h2>
        <p className="site-page-content-text">
          When you order a travel voucher for Jerusalem – Yitzhak Navon station, your phone number, the verification code and the
          trip details (train number, date, stations and number of passengers) are sent directly from your device to Israel
          Railways, and don't pass through our servers. Israel Railways texts you the verification code and the voucher, and
          handles these details under its own privacy policy.
        </p>
        <p className="site-page-content-text">
          The voucher and the last phone number you entered are saved on your device only, to show the voucher and prefill the
          number next time. The voucher is deleted from your device the next time you open the app, starting a day after the ride.
          Your phone number and verification code are not collected by PostHog or Sentry, and are hidden in session replays.
        </p>
        <p className="site-page-content-text">
          When you view a route through Yitzhak Navon, the app checks with Israel Railways whether vouchers are left for the
          train. These requests contain no identifying information, except in the few minutes after you verify your phone number,
          when they include your Israel Railways sign-in details.
        </p>
        <h2 className="site-page-content-subtitle">Financial support</h2>
        <p className="site-page-content-text">
          Payments through Stripe are received by Tepper Guy e.v., a business registered in Hungary, which is responsible for the
          information related to the payment.
        </p>
        <p className="site-page-content-text">
          Stripe gives us your name, email address, country, the amount, and partial details of the payment method. We never
          receive your full card number.
        </p>
        <p className="site-page-content-text">
          We use this information to receive your support, issue refunds and invoices, and meet our tax obligations. We keep it
          for as long as the law requires and don't use it for advertising. Stripe also processes it under{" "}
          <a href="https://stripe.com/privacy" target="_blank" rel="noopener noreferrer">
            its own privacy policy
          </a>
          , possibly outside the European Union.
        </p>
        <p className="site-page-content-text">
          To see, correct or delete this information, write to{" "}
          <a href="mailto:feedback@better-rail.co.il">feedback@better-rail.co.il</a>. You can also complain to a data protection
          authority.
        </p>
        <h2 className="site-page-content-subtitle">Where our data comes from</h2>
        <p className="site-page-content-text">
          Train schedules, routes and real-time information about delays, cancellations and platform changes come from Israel
          Railways.
        </p>
        <p className="site-page-content-text">
          When you search in the app or on this website, our servers ask Israel Railways for the trains on that route, sending the
          origin and destination stations, the date and the time. The request comes from our servers, not from your device, and
          contains no identifying information. During a Better Rail Live ride, our servers send Israel Railways the same route
          details to keep the ride up to date.
        </p>
        <p className="site-page-content-text">
          We don't store your searches. On the website, your recent searches are kept only in your own browser.
        </p>
        <p className="site-page-content-last-updated">Last updated on January 1st, 2027</p>
      </ContentPage>
    )
  }

  return (
    <ContentPage title="מדיניות פרטיות">
      <p className="site-page-content-text">
        אנו משתמשים ב-PostHog כדי להבין כיצד נעשה שימוש באפליקציה ובאתר ולשפר אותם. הוא אוסף מזהה מכשיר אנונימי, פרטי מכשיר ומערכת
        הפעלה, שפת ממשק וסטטיסטיקות שימוש, הנשמרים בשרתי PostHog באיחוד האירופי. אנחנו לא מאחסנים את המסלולים המועדפים עליך ואת
        היסטוריית החיפושים שלך, ואיננו חולקים מידע זה עם צדדים שלישיים.
      </p>
      <p className="site-page-content-text">
        אנו משתמשים ב-Sentry כדי לנטר קריסות ושגיאות באפליקציה. הוא אוסף מידע על המכשיר, לוגים ופרטי אבחון, ומקליט הקלטת מסך
        (Session Replay) של הפעלות שבהן אירעה שגיאה. ההקלטות מתעדות את מסכי האפליקציה בלבד, ללא שמע, ואינן משויכות אליך.
      </p>
      <p className="site-page-content-text">
        חיפושי המסלולים באפליקציה ובאתר עוברים דרך השרתים שלנו לרכבת ישראל, אך אינם נשמרים אצלנו (ראו "מקורות המידע" למטה). מידע
        אישי אשר מוזן באפליקציה לא עובר אלינו.
      </p>
      <p className="site-page-content-text">תמיד ניתן לבטל את איסוף הנתונים על ידי השבתת האפשרות "טלמטריה" בהגדרות האפליקציה</p>
      <h2 className="site-page-content-subtitle">Better Rail Live</h2>
      <p className="site-page-content-text">באפליקציה ניתן לקבל עדכונים חיים על נסיעה ספציפית ברכבת.</p>
      <p className="site-page-content-text">
        כדי שתכונה זו תפעל, אנו שומרים את פרטי הנסיעה במהלך הנסיעה בצורה אנונימית. אנו גם מאחסנים לוגים של השרת כדי לעזור לנו
        לזהות ולפתור בעיות.
      </p>
      <h2 className="site-page-content-subtitle">שוברי נסיעה לירושלים</h2>
      <p className="site-page-content-text">
        בהזמנת שובר נסיעה לתחנת ירושלים – יצחק נבון, מספר הטלפון, קוד האימות ופרטי הנסיעה (מספר הרכבת, התאריך, התחנות ומספר
        הנוסעים) נשלחים ישירות מהמכשיר שלך לרכבת ישראל, ואינם עוברים דרך השרתים שלנו. רכבת ישראל שולחת את קוד האימות ואת השובר
        ב-SMS, ומעבדת את הפרטים בהתאם למדיניות הפרטיות שלה.
      </p>
      <p className="site-page-content-text">
        השובר ומספר הטלפון האחרון שהזנת נשמרים במכשיר שלך בלבד, כדי להציג את השובר ולמלא את המספר מראש בפעם הבאה. השובר נמחק
        מהמכשיר בפתיחה הבאה של האפליקציה, החל מיום לאחר הנסיעה. מספר הטלפון וקוד האימות אינם נאספים ב-PostHog וב-Sentry, ומוסתרים
        בהקלטות המסך.
      </p>
      <p className="site-page-content-text">
        בצפייה במסלול שעובר בתחנת יצחק נבון, האפליקציה בודקת מול רכבת ישראל אם נותרו שוברים לרכבת. בקשות אלה אינן כוללות מידע
        מזהה, למעט בדקות שלאחר אימות מספר הטלפון, שבהן הן כוללות את פרטי ההתחברות שלך לרכבת ישראל.
      </p>
      <h2 className="site-page-content-subtitle">תמיכה כספית</h2>
      <p className="site-page-content-text">
        תשלום דרך Stripe מתקבל על ידי <bdi>Tepper Guy e.v.</bdi>, עסק הרשום בהונגריה, שאחראי על המידע הקשור לתשלום.
      </p>
      <p className="site-page-content-text">
        אנחנו מקבלים מ-Stripe את השם, כתובת הדוא"ל, המדינה, הסכום ופרטים חלקיים על אמצעי התשלום. מספר הכרטיס המלא לא מגיע אלינו.
      </p>
      <p className="site-page-content-text">
        המידע משמש לקבלת התמיכה, להחזרים, להפקת חשבוניות ולעמידה בחובות מס. הוא נשמר כל עוד החוק מחייב, ולא משמש לפרסום. Stripe
        מעבדת את המידע גם לפי{" "}
        <a href="https://stripe.com/privacy" target="_blank" rel="noopener noreferrer">
          מדיניות הפרטיות שלה
        </a>
        , וייתכן שגם מחוץ לאיחוד האירופי.
      </p>
      <p className="site-page-content-text">
        לעיון במידע, לתיקון או למחיקה: <a href="mailto:feedback@better-rail.co.il">feedback@better-rail.co.il</a>. אפשר גם לפנות
        בתלונה לרשות להגנת הפרטיות.
      </p>
      <h2 className="site-page-content-subtitle">מקורות המידע</h2>
      <p className="site-page-content-text">
        לוחות הזמנים, מסלולי הנסיעה והמידע בזמן אמת על עיכובים, ביטולים ושינויי רציף מתקבלים מרכבת ישראל.
      </p>
      <p className="site-page-content-text">
        בחיפוש באפליקציה או באתר, השרתים שלנו מבקשים מרכבת ישראל את הרכבות במסלול, ושולחים לה את תחנות המוצא והיעד, התאריך והשעה.
        הבקשה נשלחת מהשרתים שלנו ולא מהמכשיר שלך, ואינה כוללת מידע מזהה. במהלך נסיעה ב-Better Rail Live, השרתים שלנו שולחים לרכבת
        ישראל את אותם פרטי מסלול כדי לעדכן את הנסיעה.
      </p>
      <p className="site-page-content-text">איננו שומרים את החיפושים שלך. באתר, החיפושים האחרונים נשמרים בדפדפן שלכם בלבד.</p>
      <p className="site-page-content-last-updated">עודכן לאחרונה ב-1 בינואר 2027</p>
    </ContentPage>
  )
}

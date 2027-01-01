import { createFileRoute, Link } from "@tanstack/react-router"
import { ContentPage } from "@/components/content-page"
import { pageHead, cacheHeaders } from "@/lib/seo"

export const Route = createFileRoute("/_site/terms")({
  head: () =>
    pageHead({
      locale: "he",
      localized: false,
      path: "/terms",
      title: "Better Rail - תקנון ותנאי שימוש",
      description: "תקנון ותנאי השימוש באתר ובאפליקציית בטר רייל, כולל תנאי התמיכה הכספית ומדיניות הביטול וההחזר.",
    }),
  headers: () => cacheHeaders(3600, 86400),
  component: () => (
    <ContentPage title="תקנון ותנאי שימוש">
      <p className="site-page-content-text">
        אתר ואפליקציית Better Rail (להלן: "האפליקציה" או "השירות") מופעלים על ידי <bdi>Tepper Guy e.v.</bdi> (מספר רישום{" "}
        <bdi>63189890</bdi>) (להלן: "בית העסק" או "אנחנו"). האפליקציה ניתנת לשימוש חופשי וללא תשלום. תקנון זה מסדיר את תנאי השימוש
        בשירות ואת תנאי התמיכה הכספית שמשתמשים רשאים להעביר לצורך המשך הפיתוח והתחזוקה של האפליקציה.
      </p>
      <p className="site-page-content-text">
        השימוש בשירות ו/או העברת תמיכה כספית מהווים הסכמה מלאה לתנאי תקנון זה. התקנון מנוסח בלשון זכר מטעמי נוחות בלבד, ומתייחס
        לכל המגדרים כאחד.
      </p>
      <h2 className="site-page-content-subtitle">מהות התמיכה</h2>
      <p className="site-page-content-text">
        התמיכה הכספית היא תשלום וולונטרי שמטרתו לסייע במימון הפיתוח, האחסון והתחזוקה של האפליקציה. אין בתמיכה משום רכישת מוצר,
        מנוי או שירות בתשלום, והאפליקציה נותרת זמינה לשימוש חינם לכל המשתמשים, בין אם תמכו ובין אם לאו. הסכום נקבע על ידי המשתמש
        במעמד התשלום.
      </p>
      <h2 className="site-page-content-subtitle">אבטחת מידע ופרטיות</h2>
      <p className="site-page-content-text">
        בית העסק נוקט באמצעי הזהירות המקובלים כדי לשמור ככל האפשר על סודיות המידע. פרטי התורמים לא ישמשו אלא לצרכי תפעול השירות
        והעברת התמיכה, ולא יימסרו לצדדים שלישיים למעט לצורך השלמת הליך התשלום או כנדרש על פי דין.
      </p>
      <p className="site-page-content-text">
        הליך התשלום מתבצע באמצעות ספק סליקה חיצוני מאובטח, ופרטי כרטיס האשראי אינם נשמרים על ידי בית העסק. למידע נוסף על המידע
        הנאסף באפליקציה ניתן לעיין ב
        <Link to="/{-$locale}/privacy-policy" params={{ locale: undefined }} className="link-underline">
          מדיניות הפרטיות
        </Link>
        .
      </p>
      <h2 className="site-page-content-subtitle">אחריות והגבלת אחריות</h2>
      <p className="site-page-content-text">
        השירות ניתן כפי שהוא ("AS IS"). בית העסק ו/או מי מטעמו לא יהיו אחראים לכל נזק ישיר ו/או עקיף שייגרם כתוצאה משימוש בשירות
        או מהסתמכות על המידע המוצג בו. נתוני מסלולי הרכבת מתקבלים מרכבת ישראל, והאחריות עליהם היא של רכבת ישראל בלבד. באחריות
        המשתמש לוודא את זמני הנסיעה מול המקורות הרשמיים של רכבת ישראל.
      </p>
      <h2 className="site-page-content-subtitle">שוברי נסיעה לירושלים</h2>
      <p className="site-page-content-text">
        האפליקציה מאפשרת להזמין שוברי נסיעה לתחנת ירושלים – יצחק נבון ממערכת ההזמנות של רכבת ישראל. השובר מונפק על ידי רכבת ישראל
        ובכפוף לתנאיה, ובית העסק אינו צד להזמנה ואינו גובה עליה תשלום. יש להזמין שוברים רק למספר טלפון שבשימושך.
      </p>
      <p className="site-page-content-text">
        השובר הקובע הוא זה שרכבת ישראל שולחת ב-SMS, וביטולו נעשה באמצעות הקישור שבהודעה. זמינות השוברים, אישור ההזמנה, ביטולה
        והכניסה לתחנה הם באחריות רכבת ישראל בלבד, ובית העסק לא יהיה אחראי לנזק שייגרם עקב תקלה בהזמנה, אי-קבלת שובר או סירוב כניסה
        לתחנה.
      </p>
      <h2 className="site-page-content-subtitle">הגבלת גיל</h2>
      <p className="site-page-content-text">
        העברת תמיכה כספית באמצעות השירות מותרת בגיל 18 ומעלה. משתמש מתחת לגיל 18 רשאי להעביר תמיכה רק בכפוף לאישור הורה או
        אפוטרופוס חוקי.
      </p>
      <h2 className="site-page-content-subtitle">אספקת השירות</h2>
      <p className="site-page-content-text">
        מדובר בשירות דיגיטלי ובתמיכה כספית בלבד, ואין אספקה או משלוח של מוצר פיזי. חשבונית תישלח לפי בקשה, בפנייה לכתובת הדוא"ל{" "}
        <a href="mailto:feedback@better-rail.co.il">feedback@better-rail.co.il</a>.
      </p>
      <h2 className="site-page-content-subtitle">מדיניות ביטול והחזר</h2>
      <p className="site-page-content-text">
        ניתן לבטל תמיכה כספית ולקבל החזר כספי מלא בתוך 14 ימים ממועד ביצוע התשלום. בקשת הביטול תיעשה בהודעה בכתב לכתובת הדוא"ל{" "}
        <a href="mailto:feedback@better-rail.co.il">feedback@better-rail.co.il</a>, תוך ציון כתובת הדוא"ל שאיתה בוצע התשלום ומועד
        התשלום.
      </p>
      <p className="site-page-content-text">
        ההחזר יבוצע באמצעי התשלום שבו בוצע התשלום, בתוך 14 ימים ממועד קבלת הבקשה. ביטול עסקה יתבצע בהתאם להוראות חוק הגנת הצרכן,
        התשמ"א-1981, והתקנות שמכוחו.
      </p>
      <h2 className="site-page-content-subtitle">פרטי העסק</h2>
      <p className="site-page-content-text">
        התמיכה הכספית נגבית על ידי <bdi>Tepper Guy e.v.</bdi>, <bdi>Nyári Pál utca 15, 2724 Újlengyel</bdi>, הונגריה. מספר רישום:{" "}
        <bdi>63189890</bdi>. מספר מס: <bdi>92632219-1-51</bdi>. רשות רושמת: <bdi>NAV</bdi>. ליצירת קשר:{" "}
        <a href="mailto:feedback@better-rail.co.il">feedback@better-rail.co.il</a>.
      </p>
      <p className="site-page-content-text">
        אחסון האתר: <bdi>Cloudflare, Inc., 101 Townsend St, San Francisco, CA 94107, USA</bdi>, <bdi>support@cloudflare.com</bdi>.
      </p>
      <p className="site-page-content-last-updated">עודכן לאחרונה ב-1 בינואר 2027</p>
    </ContentPage>
  ),
})

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.AdaptiveIconDrawable;
import android.graphics.drawable.Drawable;
import android.os.Looper;
import android.util.Base64;
import java.io.ByteArrayOutputStream;

/**
 * Prints the icons of the packages named on the command line, one per line:
 * the package, a space, and a PNG in base64. Runs on the phone through
 * app_process, as the shell user, and changes nothing there.
 */
public final class AppIcons {
    private static final int SIZE = 174; // a 58 pt tile at 3x
    private static final int ANY_USER = 0x00400000; // PackageManager.MATCH_ANY_USER

    public static void main(String[] packages) throws Exception {
        Looper.prepareMainLooper();
        Class<?> type = Class.forName("android.app.ActivityThread");
        Object thread = type.getMethod("systemMain").invoke(null);
        Context context = (Context) type.getMethod("getSystemContext").invoke(thread);
        PackageManager manager = context.getPackageManager();
        for (String name : packages) {
            try {
                ApplicationInfo info = manager.getApplicationInfo(name, ANY_USER);
                System.out.println(name + " " + encode(draw(manager.getApplicationIcon(info))));
            } catch (Exception e) {
                System.err.println(name + ": " + e);
            }
        }
        System.exit(0); // systemMain leaves threads behind
    }

    private static Bitmap draw(Drawable icon) {
        Bitmap bitmap = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(bitmap);
        if (icon instanceof AdaptiveIconDrawable) {
            // Unmasked, so the Mac side can round it its own way. The layers
            // reach a quarter further out than the visible icon on every side.
            AdaptiveIconDrawable adaptive = (AdaptiveIconDrawable) icon;
            paint(adaptive.getBackground(), canvas, SIZE / 4);
            paint(adaptive.getForeground(), canvas, SIZE / 4);
        } else {
            paint(icon, canvas, 0);
        }
        return bitmap;
    }

    private static void paint(Drawable layer, Canvas canvas, int overhang) {
        if (layer == null) return;
        layer.setBounds(-overhang, -overhang, SIZE + overhang, SIZE + overhang);
        layer.draw(canvas);
    }

    private static String encode(Bitmap bitmap) {
        ByteArrayOutputStream png = new ByteArrayOutputStream();
        bitmap.compress(Bitmap.CompressFormat.PNG, 100, png);
        return Base64.encodeToString(png.toByteArray(), Base64.NO_WRAP);
    }
}

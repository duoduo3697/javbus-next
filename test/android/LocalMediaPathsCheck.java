import io.github.jnext.LocalMediaPaths;
import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;
public class LocalMediaPathsCheck {
 interface Work { void run() throws Exception; }
 static void denied(Work w) throws Exception { try { w.run(); throw new AssertionError("escape accepted"); } catch (SecurityException expected) { } }
 public static void main(String[] args) throws Exception {
  Path base=Files.createTempDirectory("jnext-paths-");
  try {
   Path storage=Files.createDirectories(base.resolve("storage"));
   Path root=Files.createDirectories(storage.resolve("Android/data/test.app/files/videos"));
   Path outside=Files.createDirectories(base.resolve("outside"));
   LocalMediaPaths p=new LocalMediaPaths(storage.toString());
   if (!p.root(root.toString()).equals(root.toFile().getCanonicalFile())) throw new AssertionError();
   denied(()->p.browse(outside.toString()));
   denied(()->p.root(storage.toString()));
   denied(()->p.root(storage.resolve("Android/data").toString()));
   denied(()->p.child(root.toFile().getCanonicalFile(),"../../../../../../outside"));
   denied(()->p.child(root.toFile().getCanonicalFile(),outside.toString()));
   Path link=root.resolve("escape");Files.createSymbolicLink(link,outside);
   denied(()->p.child(root.toFile().getCanonicalFile(),"escape/private.mp4"));
   Path prefix=Files.createDirectories(root.resolveSibling("videos-elsewhere"));
   denied(()->p.child(root.toFile().getCanonicalFile(),"../videos-elsewhere/a.mp4"));
   if (!p.child(root.toFile().getCanonicalFile(),"a.mp4").equals(root.resolve("a.mp4").toFile().getCanonicalFile())) throw new AssertionError();
   System.out.println("Path boundary assertions passed");
  } finally { try (java.util.stream.Stream<Path> s=Files.walk(base)) { s.sorted(java.util.Comparator.reverseOrder()).forEach(x->{try {Files.delete(x);}catch(Exception e){throw new RuntimeException(e);}}); } }
 }
}

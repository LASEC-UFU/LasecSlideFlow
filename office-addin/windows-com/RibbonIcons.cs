using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace LasecSlideFlow.PowerPointAddin
{
    /// <summary>
    /// Ribbon icons drawn by the add-in, so they do not depend on imageMso
    /// names that a given Office build may not have. Office receives them as
    /// 32-bit DIBs with alpha (customUI loadImage).
    /// </summary>
    internal static class RibbonIcons
    {
        private const int Size = 32;
        private static readonly Dictionary<string, object> Cache = new Dictionary<string, object>();
        private static readonly Color Blue = Color.FromArgb(0x2B, 0x57, 0x9A);
        private static readonly Color Green = Color.FromArgb(0x10, 0x7C, 0x41);

        internal static object Load(string id)
        {
            if (Cache.TryGetValue(id, out var cached)) return cached;
            using (var bitmap = new Bitmap(Size, Size, PixelFormat.Format32bppPArgb))
            {
                using (var g = Graphics.FromImage(bitmap))
                {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                    g.Clear(Color.Transparent);
                    switch (id)
                    {
                        case "quizInsert": DrawInsertQuiz(g); break;
                        case "quizConfigure": DrawConfigureQuiz(g); break;
                        case "quizPaste": DrawPaste(g); break;
                        default: return null;
                    }
                }
                var picture = ToPicture(bitmap);
                Cache[id] = picture;
                return picture;
            }
        }

        /// <summary>A slide with a question mark and a "+" badge.</summary>
        private static void DrawInsertQuiz(Graphics g)
        {
            Slide(g, new RectangleF(2.5f, 5.5f, 24, 19));
            QuestionMark(g, new RectangleF(2.5f, 5.5f, 24, 19));
            using (var brush = new SolidBrush(Green)) g.FillEllipse(brush, 18, 17, 13, 13);
            using (var pen = new Pen(Color.White, 2.2f))
            {
                g.DrawLine(pen, 24.5f, 19.8f, 24.5f, 27.2f);
                g.DrawLine(pen, 20.8f, 23.5f, 28.2f, 23.5f);
            }
        }

        /// <summary>A question list: boxes with ticks, one per alternative.</summary>
        private static void DrawConfigureQuiz(Graphics g)
        {
            Slide(g, new RectangleF(2.5f, 2.5f, 27, 27));
            using (var line = new Pen(Color.FromArgb(0x60, 0x60, 0x60), 2f))
            using (var box = new Pen(Blue, 1.6f))
            using (var tick = new Pen(Green, 2.2f) { StartCap = LineCap.Round, EndCap = LineCap.Round })
            {
                for (var row = 0; row < 3; row++)
                {
                    var y = 7.5f + row * 7.5f;
                    g.DrawRectangle(box, 7, y, 5.5f, 5.5f);
                    g.DrawLine(line, 16, y + 2.75f, 25.5f, y + 2.75f);
                }
                g.DrawLines(tick, new[] { new PointF(7.8f, 17.6f), new PointF(9.6f, 19.6f), new PointF(13.6f, 14.4f) });
            }
        }

        /// <summary>A clipboard with "{ }" (pasted JSON or XML).</summary>
        private static void DrawPaste(Graphics g)
        {
            using (var board = new SolidBrush(Color.FromArgb(0xC8, 0x9B, 0x5A)))
            using (var paper = new SolidBrush(Color.White))
            using (var edge = new Pen(Color.FromArgb(0x7A, 0x5A, 0x2E), 1.2f))
            {
                g.FillRectangle(board, 5, 4, 22, 26);
                g.DrawRectangle(edge, 5, 4, 22, 26);
                g.FillRectangle(paper, 8, 9, 16, 18);
                using (var clip = new SolidBrush(Color.FromArgb(0x60, 0x60, 0x60))) g.FillRectangle(clip, 11, 2, 10, 5);
            }
            using (var font = new Font("Consolas", 11f, FontStyle.Bold, GraphicsUnit.Pixel))
            using (var brush = new SolidBrush(Blue))
            using (var format = new StringFormat(StringFormatFlags.NoWrap) { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center })
            {
                g.DrawString("{}", font, brush, new RectangleF(4, 9, 24, 18), format);
            }
        }

        private static void Slide(Graphics g, RectangleF r)
        {
            using (var fill = new SolidBrush(Color.White))
            using (var pen = new Pen(Blue, 1.6f))
            using (var path = Rounded(r, 2.5f))
            {
                g.FillPath(fill, path);
                g.DrawPath(pen, path);
            }
        }

        private static void QuestionMark(Graphics g, RectangleF r)
        {
            using (var font = new Font("Segoe UI", 15f, FontStyle.Bold, GraphicsUnit.Pixel))
            using (var brush = new SolidBrush(Blue))
            using (var format = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center })
            {
                g.DrawString("?", font, brush, new RectangleF(r.X - 3, r.Y, r.Width, r.Height), format);
            }
        }

        private static GraphicsPath Rounded(RectangleF r, float radius)
        {
            var d = radius * 2;
            var path = new GraphicsPath();
            path.AddArc(r.X, r.Y, d, d, 180, 90);
            path.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            path.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }

        // ---- 32-bit DIB with premultiplied alpha → IPictureDisp ----

        private static object ToPicture(Bitmap bitmap)
        {
            var header = new BITMAPINFOHEADER
            {
                biSize = Marshal.SizeOf(typeof(BITMAPINFOHEADER)),
                biWidth = bitmap.Width,
                biHeight = -bitmap.Height, // top-down
                biPlanes = 1,
                biBitCount = 32,
            };
            var hbitmap = CreateDIBSection(IntPtr.Zero, ref header, 0, out var bits, IntPtr.Zero, 0);
            if (hbitmap == IntPtr.Zero) return null;
            var data = bitmap.LockBits(new Rectangle(0, 0, bitmap.Width, bitmap.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppPArgb);
            try
            {
                var bytes = new byte[data.Stride * data.Height];
                Marshal.Copy(data.Scan0, bytes, 0, bytes.Length);
                Marshal.Copy(bytes, 0, bits, bytes.Length);
            }
            finally { bitmap.UnlockBits(data); }

            var desc = new PICTDESC
            {
                // sizeof(PICTDESC): the union is 16 bytes on x64, 12 on x86.
                cbSizeOfStruct = IntPtr.Size == 8 ? 24 : 20,
                picType = 1, // PICTYPE_BITMAP
                hbitmap = hbitmap,
            };
            var iid = new Guid("7BF80981-BF32-101A-8BBB-00AA00300CAB"); // IPictureDisp
            OleCreatePictureIndirect(ref desc, ref iid, true, out var picture);
            return picture;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct BITMAPINFOHEADER
        {
            public int biSize, biWidth, biHeight;
            public short biPlanes, biBitCount;
            public int biCompression, biSizeImage, biXPelsPerMeter, biYPelsPerMeter, biClrUsed, biClrImportant;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct PICTDESC
        {
            public int cbSizeOfStruct, picType;
            public IntPtr hbitmap, hpal;
            public int padding; // room for the x86 union
        }

        [DllImport("gdi32.dll")]
        private static extern IntPtr CreateDIBSection(IntPtr hdc, ref BITMAPINFOHEADER info, uint usage, out IntPtr bits, IntPtr section, uint offset);

        [DllImport("oleaut32.dll", PreserveSig = false)]
        private static extern void OleCreatePictureIndirect(ref PICTDESC desc, ref Guid iid, [MarshalAs(UnmanagedType.Bool)] bool own,
            [MarshalAs(UnmanagedType.IDispatch)] out object picture);
    }
}

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Xml;

internal static class RecordOsUsbCheck
{
    private const int AppleServicePort = 27015;
    private const ushort IpadPort = 47803;
    private const int MaxReply = 1024 * 1024;

    public static int Main(string[] args)
    {
        try
        {
            if (args.Length != 0 && (args.Length != 1 || args[0] != "--list"))
                throw new ArgumentException("Usage : RecordOsUsbCheck.exe [--list]");

            List<int> devices = ListUsbDevices();
            Console.WriteLine("Appareils Apple connectés par USB : " + devices.Count);
            if (args.Length == 1) return devices.Count > 0 ? 0 : 1;
            if (devices.Count != 1)
                throw new IOException("Branchez un seul appareil Apple avec un câble USB de données.");

            using (TcpClient client = OpenAppleService())
            using (NetworkStream stream = client.GetStream())
            {
                var connection = Request(stream, "Connect",
                    "<key>DeviceID</key><integer>" + devices[0] + "</integer>" +
                    "<key>PortNumber</key><integer>" + unchecked((ushort)IPAddress.HostToNetworkOrder((short)IpadPort)) + "</integer>");
                if (Get(connection, "Number", "integer") != "0")
                    throw new IOException("L’iPad ne répond pas. Ouvrez Réglages > Vérifier le câble USB dans Record OS et laissez cet écran ouvert.");

                var sample = new byte[16];
                using (var source = RandomNumberGenerator.Create()) source.GetBytes(sample);
                byte[] request = Combine(Encoding.ASCII.GetBytes("VP-USB-1"), sample);
                byte[] expected = Combine(Encoding.ASCII.GetBytes("VP-USB-OK"), sample);
                var stopwatch = Stopwatch.StartNew();
                stream.Write(request, 0, request.Length);
                byte[] reply = ReadExactly(stream, expected.Length);
                stopwatch.Stop();
                for (int i = 0; i < reply.Length; i++)
                    if (reply[i] != expected[i]) throw new IOException("Réponse de diagnostic inattendue.");
                stream.WriteByte(1);

                Console.WriteLine("Aller-retour USB confirmé : " + stopwatch.Elapsed.TotalMilliseconds.ToString("0.0") + " ms.");
            }
            return 0;
        }
        catch (Exception e)
        {
            if (!(e is IOException || e is SocketException || e is XmlException || e is ArgumentException)) throw;
            Console.Error.WriteLine(e.Message);
            return 1;
        }
    }

    private static TcpClient OpenAppleService()
    {
        var client = new TcpClient(AddressFamily.InterNetwork);
        try
        {
            client.Connect(IPAddress.Loopback, AppleServicePort);
            client.NoDelay = true;
            client.ReceiveTimeout = 4000;
            client.SendTimeout = 4000;
            return client;
        }
        catch (SocketException)
        {
            client.Dispose();
            throw new IOException("Service Apple USB indisponible. Ouvrez Apple Devices et vérifiez que l’iPad y apparaît.");
        }
    }

    private static List<int> ListUsbDevices()
    {
        var ids = new List<int>();
        using (TcpClient client = OpenAppleService())
        using (NetworkStream stream = client.GetStream())
        {
            XmlElement response = Request(stream, "ListDevices", "");
            XmlElement devices = GetElement(response, "DeviceList", "array");
            if (devices == null) throw new IOException("Inventaire USB Apple indisponible.");
            foreach (XmlNode node in devices.ChildNodes)
            {
                var device = node as XmlElement;
                if (device == null || device.Name != "dict") continue;
                XmlElement properties = GetElement(device, "Properties", "dict");
                int id;
                if (properties != null && Get(properties, "ConnectionType", "string") == "USB" &&
                    int.TryParse(Get(device, "DeviceID", "integer"), out id) && id > 0)
                    ids.Add(id);
            }
        }
        return ids;
    }

    private static XmlElement Request(NetworkStream stream, string messageType, string fields)
    {
        byte[] body = Encoding.UTF8.GetBytes("<?xml version=\"1.0\" encoding=\"UTF-8\"?>" +
            "<plist version=\"1.0\"><dict><key>MessageType</key><string>" + messageType + "</string>" +
            "<key>ProgName</key><string>Record OS USB Check</string>" +
            "<key>ClientVersionString</key><string>Record OS USB Check</string>" +
            "<key>kLibUSBMuxVersion</key><integer>3</integer>" + fields + "</dict></plist>");
        using (var packet = new MemoryStream())
        using (var writer = new BinaryWriter(packet))
        {
            writer.Write(body.Length + 16);
            writer.Write(1);
            writer.Write(8);
            writer.Write(1);
            writer.Write(body);
            byte[] bytes = packet.ToArray();
            stream.Write(bytes, 0, bytes.Length);
        }

        byte[] header = ReadExactly(stream, 16);
        int size = BitConverter.ToInt32(header, 0);
        if (size <= 16 || size > MaxReply || BitConverter.ToInt32(header, 4) != 1 ||
            BitConverter.ToInt32(header, 8) != 8 || BitConverter.ToInt32(header, 12) != 1)
            throw new IOException("En-tête de réponse USB invalide.");

        byte[] plist = ReadExactly(stream, size - 16);
        var xml = new XmlDocument { XmlResolver = null };
        var settings = new XmlReaderSettings { DtdProcessing = DtdProcessing.Ignore, XmlResolver = null };
        using (XmlReader reader = XmlReader.Create(new MemoryStream(plist), settings)) xml.Load(reader);
        var dict = xml.SelectSingleNode("/plist/dict") as XmlElement;
        if (dict == null) throw new IOException("Réponse de service USB invalide.");
        return dict;
    }

    private static byte[] ReadExactly(Stream stream, int size)
    {
        var bytes = new byte[size];
        int received = 0;
        while (received < bytes.Length)
        {
            int count = stream.Read(bytes, received, bytes.Length - received);
            if (count == 0) throw new IOException("La connexion USB s’est fermée.");
            received += count;
        }
        return bytes;
    }

    private static byte[] Combine(byte[] first, byte[] second)
    {
        byte[] bytes = new byte[first.Length + second.Length];
        Buffer.BlockCopy(first, 0, bytes, 0, first.Length);
        Buffer.BlockCopy(second, 0, bytes, first.Length, second.Length);
        return bytes;
    }

    private static XmlElement GetElement(XmlElement dict, string key, string kind)
    {
        foreach (XmlNode node in dict.ChildNodes)
        {
            if (node.Name != "key" || node.InnerText != key) continue;
            var value = node.NextSibling as XmlElement;
            if (value != null && value.Name == kind) return value;
        }
        return null;
    }

    private static string Get(XmlElement dict, string key, string kind)
    {
        XmlElement value = GetElement(dict, key, kind);
        return value == null ? null : value.InnerText;
    }
}

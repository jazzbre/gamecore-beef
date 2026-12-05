using System;
using System.Collections;
using System.IO;
using JSON_Beef.Types;
using JSON_Beef.Serialization;

namespace GameCore
{
	struct LocalizationArgument
	{
		public StringView Name;
		public StringView Text;
		public int64 Number;
		public bool IsNumber;

		public this(StringView name, StringView text)
		{
			Name = name;
			Text = text;
			Number = 0;
			IsNumber = false;
		}

		public this(StringView name, int64 number)
		{
			Name = name;
			Text = default;
			Number = number;
			IsNumber = true;
		}

		public void AppendValue(String output)
		{
			if (IsNumber)
			{
				Number.ToString(output);
			}
			else
			{
				output.Append(Text);
			}
		}
	}

	static class LocalizationManager
	{
		public const StringView FallbackLanguage = "en";
		public const StringView LanguageNameKey = "language.name";
		private const StringView LanguageResourceFolder = "localization/";

		private static String language = new .(FallbackLanguage) ~ delete _;
		private static Dictionary<String, String> activeTexts = new .() ~ DeleteDictionaryAndKeysAndValues!(_);
		private static Dictionary<String, String> fallbackTexts = new .() ~ DeleteDictionaryAndKeysAndValues!(_);
		private static Dictionary<String, String> missingTexts = new .() ~ DeleteDictionaryAndKeysAndValues!(_);
		private static Dictionary<String, String> scannedTexts = new .() ~ DeleteDictionaryAndKeysAndValues!(_);
		private static List<String> languageCodes = new .() ~ DeleteContainerAndItems!(_);
		private static List<String> languageNames = new .() ~ DeleteContainerAndItems!(_);

		public static StringView Language => language;
		public static int LanguageCount => languageCodes.Count;
		public static StringView GetLanguageCode(int languageIndex) => languageCodes[languageIndex];
		public static StringView GetLanguageName(int languageIndex) => languageNames[languageIndex];

		public static int FindLanguageIndex(StringView code)
		{
			for (int languageIndex = 0; languageIndex < languageCodes.Count; languageIndex++)
			{
				if (languageCodes[languageIndex] == code)
				{
					return languageIndex;
				}
			}
			return -1;
		}

		public static bool SetLanguage(StringView code)
		{
			language.Set(code.IsEmpty ? FallbackLanguage : code);
			return Load();
		}

		public static bool Load()
		{
			ScanLanguages();
			ClearTexts(activeTexts);
			ClearTexts(fallbackTexts);
			ClearTexts(missingTexts);
			if (FindLanguageIndex(language) < 0)
			{
				Log.Error("Language '{}' was not found, using '{}'", scope String(language), scope String(FallbackLanguage));
				language.Set(FallbackLanguage);
			}
			let fallbackLoaded = ReadLanguage(FallbackLanguage, fallbackTexts);
			if (language != FallbackLanguage && !ReadLanguage(language, activeTexts))
			{
				language.Set(FallbackLanguage);
			}
			return fallbackLoaded;
		}

		public static StringView Get(StringView key)
		{
			if (activeTexts.TryGetValueAlt(key, let activeText))
			{
				return activeText;
			}
			if (fallbackTexts.TryGetValueAlt(key, let fallbackText))
			{
				return fallbackText;
			}
			if (missingTexts.TryGetValueAlt(key, let missingText))
			{
				return missingText;
			}
			let keyText = new String(key);
			let placeholderText = new String()..Append('#')..Append(key);
			missingTexts.Add(keyText, placeholderText);
			Log.Warning("Missing localization key '{}' for language '{}'", keyText, language);
			return placeholderText;
		}

		public static void Format(String output, StringView key, params Span<LocalizationArgument> arguments)
		{
			let text = Get(key);
			var copiedLength = 0;
			var searchStart = 0;
			while (searchStart < text.Length)
			{
				let openingBrace = text.IndexOf('{', searchStart);
				if (openingBrace < 0)
				{
					break;
				}
				let closingBrace = text.IndexOf('}', openingBrace + 1);
				if (closingBrace < 0)
				{
					break;
				}
				searchStart = openingBrace + 1;
				let placeholderName = text.Substring(openingBrace + 1, closingBrace - openingBrace - 1);
				for (let argument in arguments)
				{
					if (argument.Name != placeholderName)
					{
						continue;
					}
					output.Append(text.Substring(copiedLength, openingBrace - copiedLength));
					argument.AppendValue(output);
					copiedLength = closingBrace + 1;
					searchStart = copiedLength;
					break;
				}
			}
			output.Append(text.Substring(copiedLength));
		}

		private static void ClearTexts(Dictionary<String, String> texts)
		{
			for (let entry in texts)
			{
				delete entry.key;
				delete entry.value;
			}
			texts.Clear();
		}

		private static void ScanLanguages()
		{
			ClearAndDeleteItems!(languageCodes);
			ClearAndDeleteItems!(languageNames);
			let resources = ResourceManager.FindResourcesByType<JsonResource>();
			if (resources == null)
			{
				return;
			}
			for (let resource in resources)
			{
				if (!resource.Name.StartsWith(LanguageResourceFolder))
				{
					continue;
				}
				let code = StringView(resource.Name, LanguageResourceFolder.Length);
				if (code.IsEmpty || code.Contains('/'))
				{
					continue;
				}
				ClearTexts(scannedTexts);
				if (!ReadLanguage(code, scannedTexts))
				{
					continue;
				}
				var insertIndex = 0;
				while (insertIndex < languageCodes.Count &&
					String.Compare(languageCodes[insertIndex].Ptr, languageCodes[insertIndex].Length, code.Ptr, code.Length, false) < 0)
				{
					insertIndex++;
				}
				let languageName = scannedTexts.TryGetValueAlt(LanguageNameKey, let name) ? StringView(name) : code;
				languageCodes.Insert(insertIndex, new String(code));
				languageNames.Insert(insertIndex, new String(languageName));
			}
			ClearTexts(scannedTexts);
		}

		private static bool ReadLanguage(StringView code, Dictionary<String, String> texts)
		{
			let resourceName = scope String()..Append(LanguageResourceFolder, code);
			let resource = ResourceManager.GetResource<JsonResource>(resourceName);
			let stream = scope DynMemStream();
			if (resource == null || !ResourceManager.ReadFile(resource.JsonName, stream) || stream.Length > int32.MaxValue)
			{
				Log.Error("Could not read {}.json", resourceName);
				return false;
			}
			let json = StringView((char8*)stream.Ptr, (int)stream.Length);
			JSONObject document;
			switch (JSONParser.ParseObject(json))
			{
			case .Ok(let parsedDocument):
				document = parsedDocument;
			case .Err(let error):
				Log.Error("Invalid {}.json: {}", resourceName, error);
				return false;
			}
			defer delete document;
			for (let entry in document.[Friend]_dictionary)
			{
				let text = (document.GetValueType(entry.key) == .STRING && entry.value.HasValue) ? entry.value.Get<String>() : null;
				if (text == null)
				{
					Log.Warning("{}.json: '{}' is not a string", resourceName, entry.key);
					continue;
				}
				if (texts.TryAdd(entry.key, let keyPointer, let valuePointer))
				{
					*keyPointer = new String(entry.key);
					*valuePointer = new String(text);
				}
			}
			return true;
		}
	}
}

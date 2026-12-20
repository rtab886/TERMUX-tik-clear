#!/data/data/com.termux/files/usr/bin/bash

echo "🧼 Digite o caminho completo da imagem:"
IFS= read -r caminho

if [ ! -f "$caminho" ]; then
    echo "❌ Arquivo não encontrado; a imagem não foi sanitizada!" >&2
    exit 1
fi

if ! command -v exiftool >/dev/null 2>&1 || ! command -v perl >/dev/null 2>&1; then
    echo "❌ ExifTool ou Perl não está disponível; a imagem não foi sanitizada!" >&2
    exit 1
fi

parse_exif_report() {
    local mode="$1"
    local expected_format="${2-}"

    perl -MJSON::PP -e '
    use strict;
    use warnings;

    my ($mode, $expected_format) = @ARGV;
    exit 2 unless defined($mode)
        && ($mode eq "identify" || $mode eq "verify");

    my $json = do { local $/; <STDIN> };
    my $documents = eval { JSON::PP->new->decode($json) };
    exit 2 unless ref($documents) eq "ARRAY"
        && @{$documents} == 1
        && ref($documents->[0]) eq "HASH";

    my $tags = $documents->[0];
    exit 2 unless exists($tags->{SourceFile})
        && defined($tags->{SourceFile})
        && !ref($tags->{SourceFile})
        && length($tags->{SourceFile});

    my (@file_types, @mime_types, @entries);

    for my $key (keys %{$tags}) {
        next if $key eq "SourceFile";
        my @parts = split /:/, $key, -1;
        exit 2 unless @parts >= 2 && !grep { !length($_) } @parts;
        my $group = $parts[0];
        my $tag = $parts[-1];
        my $value = $tags->{$key};

        exit 2 unless defined($value) && !ref($value);
        exit 2 if $tag =~ /\A(?:Error|Warning)(?: \([0-9]+\))?\z/;
        push @file_types, $value
            if $group eq "File" && $tag eq "FileType";
        push @mime_types, $value
            if $group eq "File" && $tag eq "MIMEType";
        push @entries, [$group, $tag, $value];
    }

    exit 2 unless @file_types == 1 && @mime_types == 1;

    my $format;
    if ($file_types[0] eq "JPEG" && $mime_types[0] eq "image/jpeg") {
        $format = "JPEG";
    } elsif ($file_types[0] eq "PNG" && $mime_types[0] eq "image/png") {
        $format = "PNG";
    } else {
        exit 2;
    }

    if ($mode eq "identify") {
        print "$format\n";
        exit 0;
    }

    exit 2 unless defined($expected_format) && $format eq $expected_format;

    my %allowed = map { $_ => 1 } qw(
        ExifTool:ExifToolVersion
        System:FileName System:Directory System:FileSize
        System:FileModifyDate System:FileAccessDate
        System:FileInodeChangeDate System:FilePermissions
        File:FileType File:FileTypeExtension File:MIMEType
        Composite:ImageSize Composite:Megapixels
    );

    if ($format eq "JPEG") {
        $allowed{$_} = 1 for qw(
            File:ImageWidth File:ImageHeight File:EncodingProcess
            File:BitsPerSample File:ColorComponents File:YCbCrSubSampling
            JPEG:ImageWidth JPEG:ImageHeight JPEG:EncodingProcess
            JPEG:BitsPerSample JPEG:ColorComponents JPEG:YCbCrSubSampling
            JFIF:JFIFVersion JFIF:ResolutionUnit
            JFIF:XResolution JFIF:YResolution
            Adobe:DCTEncodeVersion Adobe:APP14Flags0
            Adobe:APP14Flags1 Adobe:ColorTransform
        );
    } else {
        $allowed{$_} = 1 for qw(
            File:ImageWidth File:ImageHeight File:BitDepth File:ColorType
            File:Compression File:Filter File:Interlace
            PNG:ImageWidth PNG:ImageHeight PNG:BitDepth PNG:ColorType
            PNG:Compression PNG:Filter PNG:Interlace
            PNG:Palette PNG:Transparency PNG:ImageData
            PNG:Gamma PNG:SRGBRendering PNG:SignificantBits
            PNG:WhitePointX PNG:WhitePointY
            PNG:RedX PNG:RedY PNG:GreenX PNG:GreenY PNG:BlueX PNG:BlueY
            PNG:BackgroundColor
            PNG:PixelsPerUnitX PNG:PixelsPerUnitY PNG:PixelUnits
            PNG:AnimationFrames PNG:AnimationPlays
        );
    }

    my (@widths, @heights);
    for my $entry (@entries) {
        my ($group, $tag, $value) = @{$entry};
        exit 3 unless $allowed{"$group:$tag"};

        if ($tag eq "ImageWidth" && ($group eq "File" || $group eq $format)) {
            push @widths, $value;
        } elsif ($tag eq "ImageHeight"
            && ($group eq "File" || $group eq $format)) {
            push @heights, $value;
        }
    }

    exit 2 unless @widths && @heights
        && !grep { $_ !~ /\A[1-9][0-9]*\z/ } (@widths, @heights);
    my %width_values = map { $_ => 1 } @widths;
    my %height_values = map { $_ => 1 } @heights;
    exit 2 unless keys(%width_values) == 1 && keys(%height_values) == 1;
    exit 0;
' "$mode" "$expected_format" 2>/dev/null
}

# Identifique o conteúdo antes de permitir uma alteração no arquivo.
format_json=$(exiftool -j -a -G1:4 -s \
    -FileType -MIMEType -warning -error -- "$caminho" 2>/dev/null)
format_read_status=$?
if [ "$format_read_status" -ne 0 ] || [ -z "$format_json" ]; then
    unset format_json
    echo "❌ Não foi possível identificar a imagem; ela não foi sanitizada!" >&2
    exit 1
fi

image_format=$(printf '%s' "$format_json" | parse_exif_report identify)
format_status=$?
unset format_json
if [ "$format_status" -ne 0 ]; then
    echo "❌ Formato não suportado ou imagem inválida; somente JPEG e PNG podem ser sanitizados!" >&2
    exit 1
fi

if ! exiftool -all= -overwrite_original -- "$caminho" >/dev/null; then
    echo "❌ Falha ao remover metadados; a imagem não foi sanitizada!" >&2
    exit 1
fi

# Reabra o arquivo e mantenha os valores das tags somente no pipe de verificação.
verification_json=$(exiftool -j -all -a -u -ee -G1:4 -s \
    -api ScanForXMP=1 -warning -error -- "$caminho" 2>/dev/null)
read_status=$?
if [ "$read_status" -ne 0 ] || [ -z "$verification_json" ]; then
    unset verification_json
    echo "❌ Não foi possível reler e verificar a imagem; ela não deve ser considerada sanitizada!" >&2
    exit 1
fi

printf '%s' "$verification_json" | parse_exif_report verify "$image_format"
verification_status=$?
unset verification_json
unset image_format

case "$verification_status" in
    0)
        echo "✅ Nenhum metadado não estrutural remanescente foi detectado pelo ExifTool."
        ;;
    3)
        echo "❌ Metadados não estruturais ainda foram detectados; a imagem não deve ser publicada!" >&2
        exit 1
        ;;
    *)
        echo "❌ Não foi possível confirmar uma imagem JPEG ou PNG legível e sem avisos; ela não deve ser considerada sanitizada!" >&2
        exit 1
        ;;
esac

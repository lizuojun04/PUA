import common from '@ohos.app.ability.common';
import scanCore from './@hms.core.scan.scanCore';
declare namespace scanBarcode {
  interface ScanOptions { scanTypes?: Array<scanCore.ScanType>; enableMultiMode?: boolean; enableAlbum?: boolean; }
  interface ScanResult { scanType: scanCore.ScanType; originalValue: string; }
  function startScanForResult(context: common.Context, options?: ScanOptions): Promise<ScanResult>;
}

export default scanBarcode;
